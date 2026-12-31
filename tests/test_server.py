#!/usr/bin/env python3
"""Runs the MacYMO server with a stand-in for macOS printing, sends it labels
the way a website does, and reads what would have been printed.

Usage: tests/test_server.py      (needs a Mac; nothing is printed)
"""
import base64
import glob
import http.client
import json
import os
import plistlib
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
import unittest
import urllib.parse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAKE = """#!/bin/bash
case "$(basename "$0")" in
lpstat) printf 'printer Office is idle.  enabled\\n\\tDescription: Laser\\nprinter MacYMO_LW450 is idle.  enabled\\n\\tDescription: MacYMO\\n' ;;
lpoptions) echo "PageSize/Media Size: w79h252 *w167h288 w72h72 w154h64" ;;
lp) n=$(ls "$OUT" | grep -c args); printf '%s\\n' "$@" >"$OUT/$n.args"; cp "${@: -1}" "$OUT/$n.pdf" ;;
esac
"""


def setUpModule():
    global TMP, OUT, PORT, PROCESS, CONTEXT
    TMP = tempfile.mkdtemp()
    OUT = os.path.join(TMP, "out")
    os.makedirs(OUT)
    build = [["swiftc", "-O", "-swift-version", "5", *glob.glob(ROOT + "/server/service/*.swift"), "-o", TMP + "/server"],
             ["swiftc", ROOT + "/tests/look.swift", "-o", TMP + "/look"]]
    for p in [subprocess.Popen(c) for c in build]:
        assert p.wait() == 0
    for tool in ("lp", "lpstat", "lpoptions"):
        with open(os.path.join(TMP, tool), "w") as f:
            f.write(FAKE)
        os.chmod(f.name, 0o755)
    subprocess.check_call(["/bin/bash", ROOT + "/server/server.sh", "certificate", TMP])
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        PORT = s.getsockname()[1]
    with open(TMP + "/config.json", "w") as f:
        json.dump({"port": PORT}, f)
    PROCESS = subprocess.Popen([TMP + "/server", "--data", TMP, "--tools", TMP], env={**os.environ, "OUT": OUT}, stderr=subprocess.DEVNULL)
    CONTEXT = ssl.create_default_context(cafile=TMP + "/server.crt")
    for _ in range(100):
        try:
            return socket.create_connection(("127.0.0.1", PORT), 1).close()
        except OSError:
            time.sleep(0.1)
    raise AssertionError("the server did not start")


def tearDownModule():
    PROCESS.terminate()
    PROCESS.wait()
    shutil.rmtree(TMP)


def ask(method, path, body=None, headers=None):
    c = http.client.HTTPSConnection("127.0.0.1", PORT, timeout=30, context=CONTEXT)
    c.request(method, path, body, headers or {})
    r = c.getresponse()
    return r.status, r.read().decode(), r.headers


def older(objects, size=(1581, 5040), orientation="Landscape"):
    """A label in the older format. objects are (xml, x, y, width, height)."""
    return ('<?xml version="1.0" encoding="utf-8"?><DieCutLabel Version="8.0" Units="twips"><PaperOrientation>%s</PaperOrientation>'
            '<DrawCommands><RoundRectangle X="0" Y="0" Width="%d" Height="%d" Rx="270" Ry="270"/></DrawCommands>' % (orientation, *size)
            + "".join('<ObjectInfo>%s<Bounds X="%d" Y="%d" Width="%d" Height="%d"/></ObjectInfo>' % o for o in objects) + "</DieCutLabel>")


def text(value, name="Text", h="Left", v="Top", fit="ShrinkToFit", size=12, rotation=0):
    return ('<TextObject><Name>%s</Name><Rotation>Rotation%d</Rotation><IsMirrored>False</IsMirrored><HorizontalAlignment>%s</HorizontalAlignment>'
            '<VerticalAlignment>%s</VerticalAlignment><TextFitMode>%s</TextFitMode><StyledText><Element><String>%s</String><Attributes>'
            '<Font Family="Arial" Size="%s" Bold="False"/></Attributes></Element></StyledText></TextObject>' % (name, rotation, h, v, fit, value, size))


def barcode(kind, value, size="Medium", caption="None"):
    return ('<BarcodeObject><Name>Code</Name><Rotation>Rotation0</Rotation><Text>%s</Text><Type>%s</Type><Size>%s</Size>'
            '<TextPosition>%s</TextPosition><HorizontalAlignment>Center</HorizontalAlignment></BarcodeObject>' % (value, kind, size, caption))


ALL = (300, 200, 4400, 1200)  # most of an address label


class ServerTest(unittest.TestCase):
    def setUp(self):
        for f in glob.glob(OUT + "/*"):
            os.remove(f)

    def send(self, label, records=None, params="", printer="MacYMO_LW450", command="PrintLabel"):
        data = ""
        if records:
            data = "<LabelSet>" + "".join("<LabelRecord>" + "".join('<ObjectData Name="%s">%s</ObjectData>' % kv for kv in r.items())
                                          + "</LabelRecord>" for r in records) + "</LabelSet>"
        body = urllib.parse.urlencode({"printerName": printer, "printParamsXml": params, "labelXml": label, "labelSetXml": data})
        return ask("POST", "/DYMO/DLS/Printing/" + command, body, {"Content-Type": "application/x-www-form-urlencoded"})

    def jobs(self):
        found = []
        for name in sorted(glob.glob(OUT + "/*.args")):
            with open(name) as f:
                found.append(f.read().split("\n")[:-1])
        return found

    def printed(self, label, page=1, **kw):
        status, answer, _ = self.send(label, **kw)
        self.assertEqual((status, answer), (200, "true"))
        self.assertEqual(len(self.jobs()), 1)
        return self.look(page)

    def look(self, page=1):
        return json.loads(subprocess.check_output([TMP + "/look", "page", OUT + "/0.pdf", str(page)]))

    def assertRefused(self, label, why, **kw):
        status, answer, _ = self.send(label, **kw)
        self.assertEqual(status, 500)
        self.assertIn(why, answer)
        self.assertEqual(self.jobs(), [])

    def test_only_this_mac_can_connect(self):
        out = subprocess.run(["lsof", "-nP", "-a", "-p", str(PROCESS.pid), "-iTCP", "-sTCP:LISTEN", "-Fn"], capture_output=True, text=True).stdout
        self.assertEqual([l for l in out.split("\n") if l.startswith("n")], ["n127.0.0.1:%d" % PORT])

    def test_macos_accepts_the_certificate_for_this_mac_only(self):
        for host, answer in (("127.0.0.1", "yes"), ("localhost", "yes"), ("example.com", "no")):
            out = subprocess.check_output([TMP + "/look", "trust", TMP + "/server.crt", host], text=True)
            self.assertTrue(out.startswith(answer), (host, out))
        details = subprocess.check_output(["/usr/bin/openssl", "x509", "-in", TMP + "/server.crt", "-noout", "-text"], text=True)
        self.assertIn("CA:FALSE", details)

    def test_dymos_library_finds_the_server_and_the_printer(self):
        status, answer, headers = ask("GET", "/DYMO/DLS/Printing/StatusConnected", headers={"Origin": "https://example.com"})
        self.assertEqual((status, answer, headers["Access-Control-Allow-Origin"]), (200, "true", "*"))
        _, answer, _ = ask("GET", "/DYMO/DLS/Printing/GetPrinters")
        self.assertIn("<Name>MacYMO_LW450</Name>", answer)
        self.assertIn("<IsConnected>True</IsConnected>", answer)
        self.assertNotIn("Office", answer)

    def test_asking_permission_prints_nothing(self):
        status, _, headers = ask("OPTIONS", "/api/print-label", headers={"Origin": "https://example.com", "Access-Control-Request-Method": "POST"})
        self.assertEqual((status, headers["Access-Control-Allow-Headers"]), (204, "Content-Type"))
        self.assertEqual(self.jobs(), [])

    def test_text_is_whole_and_where_it_belongs(self):
        for h, v in (("Left", "Top"), ("Center", "Middle"), ("Right", "Bottom")):
            with self.subTest(h=h, v=v):
                self.setUp()
                page = self.printed(older([(text("Jane Example\n12 Main Street", h=h, v=v), *ALL)]))
                self.assertEqual(page["text"], ["Jane Example", "12 Main Street"])
                self.assertEqual([round(s) for s in page["size"]], [252, 79])
                x0, y0, x1, y1 = page["ink"]
                self.assertTrue(x0 >= 14 and y0 >= 9 and x1 <= 236 and y1 <= 71, page["ink"])
                left, right, top, bottom = x0 - 15, 235 - x1, y0 - 10, 70 - y1
                self.assertAlmostEqual({"Left": left, "Right": right, "Center": left - right}[h], 0, delta=3)
                self.assertAlmostEqual({"Top": top, "Bottom": bottom, "Middle": top - bottom}[v], 0, delta=6)

    def test_text_too_big_for_its_space_shrinks(self):
        for fit in ("None", "ShrinkToFit", "AlwaysFit"):
            with self.subTest(fit=fit):
                self.setUp()
                page = self.printed(older([(text("One long line of text to print", fit=fit, size=60), *ALL)]))
                self.assertEqual(" ".join(page["text"]), "One long line of text to print")
                x0, y0, x1, y1 = page["ink"]
                self.assertTrue(x0 >= 14 and y0 >= 9 and x1 <= 236 and y1 <= 71, page["ink"])

    def test_upright_labels_and_turned_text(self):
        page = self.printed(older([(text("UPRIGHT", fit="AlwaysFit"), 150, 300, 1200, 600)], orientation="Portrait"))
        self.assertEqual(([round(s) for s in page["size"]], page["text"]), ([79, 252], ["UPRIGHT"]))
        self.setUp()
        page = self.printed(older([(text("TURNED", fit="AlwaysFit", rotation=90), 300, 100, 500, 1400)]))
        x0, y0, x1, y1 = page["ink"]
        self.assertGreater(y1 - y0, 2 * (x1 - x0))

    def test_barcodes_scan(self):
        every39 = "0123456789 ABCDEFG", "HIJKLMNOPQR", "STUVWXYZ-.$/+%"
        cases = [("Code128Auto", "MacYMO-123", "Code128"), ("Code128Auto", "12345678", "Code128"), ("QRCode", "https://example.com/a?b=ü", "QR"),
                 ("Pdf417", "MacYMO", "PDF417"), ("Ean13", "4006381333931", "EAN13"), ("Ean13", "590123412345", "EAN13"), ("Ean8", "96385074", "EAN8"),
                 ("UpcA", "036000291452", "EAN13"), ("ITF14", "1540014128876", "I2of5"), ("Codabar", "0123456789", "Codabar"),
                 ("Codabar", "12-$:/.+34", "Codabar")] + [("Code39", v, "Code39") for v in every39]
        for kind, value, symbology in cases:
            with self.subTest(kind=kind, value=value):
                self.setUp()
                page = self.printed(older([(barcode(kind, value, "Large"), 200, 200, 7600, 2600)], size=(3000, 8000)))
                self.assertEqual(len(page["codes"]), 1)
                name, read = page["codes"][0]
                self.assertIn(symbology, name)
                self.assertIn(value.strip(), read)

    def test_barcode_with_its_number_below(self):
        page = self.printed(older([(barcode("Code128Auto", "MACYMO123", caption="Bottom"), 331, 150, 4260, 1260)]))
        self.assertEqual((page["codes"][0][1], page["text"][-1]), ("MACYMO123", "MACYMO123"))

    def test_picture_is_the_right_way_up(self):
        # Black top half, white bottom half.
        with open(TMP + "/p.pgm", "wb") as f:
            f.write(b"P5 40 40 255\n" + b"\0" * 800 + b"\xff" * 800)
        subprocess.check_output(["sips", "-s", "format", "png", TMP + "/p.pgm", "--out", TMP + "/p.png"])
        with open(TMP + "/p.png", "rb") as f:
            data = base64.b64encode(f.read()).decode()
        image = "<ImageObject><Name>Logo</Name><Rotation>Rotation0</Rotation><Image>%s</Image><ScaleMode>Uniform</ScaleMode></ImageObject>" % data
        page = self.printed(older([(image, 1000, 200, 1000, 1000)]))
        for got, want in zip(page["ink"], (50, 10, 100, 35)):
            self.assertAlmostEqual(got, want, delta=1)

    def test_newer_format(self):
        label = ('<DesktopLabel Version="1"><DYMOLabel Version="3"><Orientation>Landscape</Orientation><DYMORect><DYMOPoint><X>0.23</X><Y>0.06</Y></DYMOPoint>'
                 '<Size><Width>3.21</Width><Height>0.9967</Height></Size></DYMORect><DynamicLayoutManager><LabelObjects><TextObject><Name>T</Name>'
                 '<Rotation>Rotation0</Rotation><HorizontalAlignment>Center</HorizontalAlignment><VerticalAlignment>Middle</VerticalAlignment><FitMode>AlwaysFit</FitMode>'
                 '<FormattedText><LineTextSpan><TextSpan><Text>First</Text><FontInfo><FontName>Segoe UI</FontName><FontSize>20</FontSize></FontInfo></TextSpan></LineTextSpan>'
                 '<LineTextSpan><TextSpan><Text>Second</Text><FontInfo><FontName>Segoe UI</FontName><FontSize>20</FontSize></FontInfo></TextSpan></LineTextSpan></FormattedText>'
                 '<ObjectLayout><DYMOPoint><X>0.5</X><Y>0.2</Y></DYMOPoint><Size><Width>2</Width><Height>0.7</Height></Size></ObjectLayout></TextObject>'
                 '</LabelObjects></DynamicLayoutManager></DYMOLabel></DesktopLabel>')
        page = self.printed(label)
        self.assertEqual(([round(s) for s in page["size"]], page["text"]), ([252, 80], ["First", "Second"]))
        self.assertIn("PageSize=w79h252", self.jobs()[0])

    def test_every_record_prints_with_its_own_text(self):
        label = older([(text("old", name="Who"), *ALL)])
        names = ["Alice Example", "Bob Example", "Carol Example"]
        self.assertEqual(self.printed(label, records=[{"Who": n} for n in names])["pages"], 3)
        self.assertEqual([self.look(i + 1)["text"] for i in range(3)], [[n] for n in names])

    def test_copies_roll_and_size_reach_the_printer(self):
        for command in ("PrintLabel", "PrintLabel2"):
            self.setUp()
            self.send(older([(text("x"), *ALL)]), command=command,
                      params="<LabelWriterPrintParams><Copies>3</Copies><TwinTurboRoll>Right</TwinTurboRoll></LabelWriterPrintParams>")
            self.assertEqual(self.jobs()[0][:-1], ["-d", "MacYMO_LW450", "-n", "3", "-o", "PageSize=w79h252", "-o", "InputSlot=Right"])

    def test_unknown_size_and_automatic_roll_are_left_to_the_driver(self):
        self.send(older([(text("x"), *ALL)], size=(2500, 7000)), params="<LabelWriterPrintParams><TwinTurboRoll>Auto</TwinTurboRoll></LabelWriterPrintParams>")
        self.assertEqual(self.jobs()[0][:-1], ["-d", "MacYMO_LW450", "-n", "1"])

    def test_what_cannot_print_whole_is_refused_with_a_reason(self):
        good = older([(text("x"), *ALL)])
        self.assertRefused("not xml", "could not be read")
        self.assertRefused(good, "no LabelWriter named Office", printer="Office")
        self.assertRefused(good, "nothing named Nobody", records=[{"Nobody": "x"}])
        self.assertRefused(good, "copies", params="<P><Copies>0</Copies></P>")
        self.assertRefused(older([("<CounterObject><Name>C</Name></CounterObject>", *ALL)]), "CounterObject is not supported")
        self.assertRefused(older([(barcode("Ean13", "4006381333930"), *ALL)]), "last digit should be 1")
        self.assertRefused(older([(barcode("Code128Auto", "far too long " * 9), *ALL)]), "doesn't fit")
        self.assertRefused(older([(barcode("DataMatrix", "x"), *ALL)]), "not supported")

    def test_preview_is_a_picture_of_the_label(self):
        _, answer, _ = ask("POST", "/DYMO/DLS/Printing/RenderLabel", urllib.parse.urlencode({"labelXml": older([(text("x"), *ALL)])}))
        self.assertTrue(base64.b64decode(json.loads(answer)).startswith(b"\x89PNG"))
        self.assertEqual(self.jobs(), [])

    def test_json_requests(self):
        body = json.dumps({"printerName": "MacYMO_LW450", "copies": 2, "label": {"xml": older([(text("From JSON"), *ALL)])}})
        _, answer, _ = ask("POST", "/api/print-label", body)
        self.assertTrue(json.loads(answer)["status"])
        self.assertEqual((self.jobs()[0][3], self.look()["text"]), ("2", ["From JSON"]))
        _, answer, _ = ask("GET", "/dcd/api/get-printers")
        self.assertEqual(json.loads(answer)["responseValue"][0]["printerResponse"]["name"], "MacYMO_LW450")

    def test_request_that_breaks_off_prints_nothing(self):
        with CONTEXT.wrap_socket(socket.create_connection(("127.0.0.1", PORT)), server_hostname="127.0.0.1") as s:
            s.sendall(b"POST /DYMO/DLS/Printing/PrintLabel HTTP/1.1\r\nContent-Length: 9999\r\n\r\nprinterName=MacYMO_LW450&labelXml=")
        time.sleep(0.5)
        self.assertEqual(self.jobs(), [])

    def test_replaces_start_up_file_it_cannot_write(self):
        with tempfile.TemporaryDirectory() as home:
            resources = home + "/Test.app/Contents/Resources"
            os.makedirs(resources)
            os.makedirs(home + "/Library/LaunchAgents")
            shutil.copy(ROOT + "/server/agent.plist", resources)
            path = home + "/Library/LaunchAgents/test.plist"
            with open(path, "w") as f:
                f.write("old")
            os.chmod(path, 0o444)  # like one that belongs to root
            subprocess.check_call(["/bin/bash", ROOT + "/server/server.sh", "agent"],
                                  env={"HOME": home, "APP": home + "/Test.app", "LABEL": "test"})
            with open(path, "rb") as f:
                self.assertEqual(plistlib.load(f)["Label"], "test")


if __name__ == "__main__":
    unittest.main()
