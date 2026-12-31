#!/usr/bin/env python3
"""Feeds CUPS raster to the filter and decodes the ESC stream it sends back.

Usage: tests/test_filter.py            (builds src/macymo_filter.c first)
       FILTER=/path/to/binary tests/test_filter.py
"""
import itertools
import os
import re
import shutil
import struct
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILTER = os.environ.get("FILTER")
K, W, RGB = 3, 0, 1  # cups_cspace_t


def setUpModule():
    global FILTER
    if not FILTER:
        FILTER = os.path.join(tempfile.mkdtemp(), "macymo-filter")
        subprocess.check_call(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-o", FILTER,
                               os.path.join(ROOT, "src", "macymo_filter.c"), "-lcups"])


def page(rows, width, bpp=1, cs=K, copies=1, end="<", size=(0, 0), roll=0):
    """One raster page; size is the label in points. The header carries
    non-zero data ahead of the pixels, as real ones do, so reading it as pixels
    shows up as stray dots."""
    h = bytearray(1796)
    h[1700:1796] = b"\xff" * 96
    for off, val in ((276, 300), (280, 300), (324, roll), (340, copies), (352, size[0]), (356, size[1]), (372, width), (376, len(rows)),
                     (384, 1 if bpp == 1 else 8), (388, bpp), (392, len(rows[0])), (400, cs)):
        struct.pack_into(end + "I", h, off, val)
    return bytes(h) + b"".join(rows)


def raster(*pages, end="<"):
    return (b"3SaR" if end == "<" else b"RaS3") + b"".join(pages)


def run(data, args=(), loaded=None, **kw):
    """loaded is the label on the (left, right) roll, as set for the printer."""
    env = {k: v for k, v in os.environ.items() if k != "PPD"}
    with tempfile.NamedTemporaryFile("w", suffix=".ppd") as f:
        if loaded:
            f.write("*DefaultLeftLabel: {}\n*DefaultRightLabel: {}\n".format(*loaded))
            f.flush()
            env["PPD"] = f.name
        return subprocess.run([FILTER, *args], input=data, capture_output=True, timeout=10, env=env, **kw)


def ppd_sizes(keyword):
    """{size name: (text, value)} for one keyword of the PPD, in file order."""
    with open(os.path.join(ROOT, "ppd", "LW450TT.ppd"), encoding="latin-1") as f:
        return {k: (text, value) for k, text, value in
                re.findall(rf'^\*{keyword} (w\d+h\d+)/([^:]*): "(.*)"$', f.read(), re.M)}


def decode(esc):
    """Returns [(label length, {row number: 84 bytes})], one entry per label fed."""
    labels, i, length, rows, y, lead = [], 0, None, {}, 0, 0
    while i < len(esc):
        assert esc[i] == 0x1B, f"lost sync at byte {i}"
        c = esc[i + 1:i + 2]
        if c == b"\x1b":
            i += 1
        elif c == b"L":
            length, i = esc[i + 2] << 8 | esc[i + 3], i + 4
        elif c == b"Q":
            i += 4
        elif c == b"q":
            i += 3
        elif c == b"B":
            lead, i = esc[i + 2], i + 3
        elif c == b"f":
            y, i = y + esc[i + 3], i + 4
        elif c == b"D":
            n = esc[i + 2]
            assert esc[i + 3] == 0x16
            assert lead + n <= 84, "row is wider than the print head"
            rows[y] = (bytes(lead) + esc[i + 4:i + 4 + n]).ljust(84, b"\0")
            y, i = y + 1, i + 4 + n
        elif c == b"G":
            labels.append((length, rows))
            rows, y, i = {}, 0, i + 2
        elif c in (b"A", b"E", b"h", b"e"):
            i += 2
        else:
            raise AssertionError(f"unknown command {c!r} at byte {i}")
    return labels


def mono(height, marks, width=672):
    rows = [bytes(width // 8)] * height
    for y, data in marks.items():
        rows[y] = data.ljust(width // 8, b"\0")
    return rows


# The 4" label: 696x1200 dots. The head reaches x 17-683 and y 70-1181.
SIZE, WIDTH, HEIGHT, LEFT, TOP = (167, 288), 696, 1200, 17, 70


def label(dots, height=HEIGHT, **kw):
    """A 4" label with the given (x, y) dots black."""
    rows = [bytearray(WIDTH // 8) for _ in range(height)]
    for x, y in dots:
        rows[y][x // 8] |= 0x80 >> x % 8
    return raster(page([bytes(r) for r in rows], WIDTH, size=SIZE, **kw))


def box(x0, y0, x1, y1):
    """The outline of a rectangle, one dot thick."""
    return ({(x, y) for x in range(x0, x1 + 1) for y in (y0, y1)}
            | {(x, y) for y in range(y0, y1 + 1) for x in (x0, x1)})


def rolls(esc):
    """What picks the roll, in order: each roll command, "E" for a label fed out
    to be torn off, and "G" for a label printed. Repeats of a roll are dropped."""
    seen = []
    for m in re.finditer(rb"\x1b(?:q(.)|([EG]))", esc):
        what = (m[1] or m[2]).decode()
        if not (m[1] and what in seen[-1:]):
            seen.append(what)
    return "".join(seen)


def pdf(pages, size=SIZE, draw="40 99 50 50 re f"):
    """A PDF with the same drawing on every page: a black square, unless told otherwise."""
    kids = " ".join(f"{n + 4} 0 R" for n in range(pages))
    objs = ["<</Type/Catalog/Pages 2 0 R>>",
            f"<</Type/Pages/Count {pages}/Kids[{kids}]/MediaBox[0 0 {size[0]} {size[1]}]>>",
            f"<</Length {len(draw)}>>stream\n{draw}\nendstream"]
    objs += ["<</Type/Page/Parent 2 0 R/Contents 3 0 R/Resources<<>>>>"] * pages
    out, at = b"%PDF-1.4\n", []
    for n, obj in enumerate(objs, 1):
        at.append(len(out))
        out += f"{n} 0 obj{obj}endobj\n".encode()
    table = "".join(f"{n:010} 00000 n \n" for n in at)
    return out + (f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n{table}"
                  f"trailer<</Size {len(objs) + 1}/Root 1 0 R>>\nstartxref\n{len(out)}\n%%EOF").encode()


class FilterTest(unittest.TestCase):
    def printed(self, data):
        """The black dots of a single 4" label, as (x, y) on the paper."""
        [(length, rows)] = self.labels(data)
        self.assertEqual(length, HEIGHT)
        return {(x + LEFT, y + TOP) for y, r in rows.items()
                for x in range(672) if r[x // 8] & 0x80 >> x % 8}

    def assertReachable(self, dots):
        xs, ys = [x for x, _ in dots], [y for _, y in dots]
        self.assertTrue(17 <= min(xs) and max(xs) < 684 and 70 <= min(ys) and max(ys) < 1182,
                        (min(xs), max(xs), min(ys), max(ys)))

    def test_page_clear_of_the_edges_prints_exactly_as_sent(self):
        dots = box(17, 70, 681, 1181) | {(x, 600) for x in range(100, 600, 2)}
        self.assertEqual(self.printed(label(dots)), dots)

    def test_page_reaching_into_an_edge_slides_clear_at_full_size(self):
        for name, at, dx, dy in (("top", (100, 0), 0, 70), ("bottom", (100, 1099), 0, -18),
                                 ("left", (0, 300), 17, 0), ("right", (595, 300), -12, 0),
                                 ("corner", (0, 0), 17, 70)):
            with self.subTest(name):
                x, y = at
                dots = box(x, y, x + 100, y + 100)
                self.assertEqual(self.printed(label(dots)), {(a + dx, b + dy) for a, b in dots})

    def test_page_too_big_for_the_head_shrinks_evenly(self):
        got = self.printed(label(box(0, 0, 695, 1199)))
        self.assertReachable(got)
        w = max(x for x, _ in got) - min(x for x, _ in got) + 1
        h = max(y for _, y in got) - min(y for _, y in got) + 1
        self.assertAlmostEqual(w / 696, h / 1200, delta=0.002)
        self.assertEqual(h, 1112)
        self.assertEqual(got, box(min(got)[0], min(got)[1], max(got)[0], max(got)[1]))

    def test_shrinking_keeps_every_thin_line_and_gap(self):
        frame = box(0, 0, 695, 1199)
        upright = {(x, y) for x in range(20, 680, 7) for y in range(100, 200)}
        flat = {(x, y) for y in range(300, 1100, 7) for x in range(100, 600)}
        got = self.printed(label(frame | upright | flat))
        self.assertReachable(got)
        def bars(line):
            return sum(p in got and q not in got for p, q in zip(line, line[1:]))
        self.assertEqual(bars([(x, 200) for x in range(17, 684)]), len(range(20, 680, 7)) + 2)
        self.assertEqual(bars([(350, y) for y in range(70, 1184)]), len(range(300, 1100, 7)) + 2)

    def test_shrinking_takes_blank_space_before_touching_the_content(self):
        """A dense patch, like a QR code, keeps every dot on a page with room around it."""
        patch = {(x, y) for x in range(100) for y in range(100) if (x // 2 * 7 + y // 2 * 5) % 11 < 5}
        got = self.printed(label(box(0, 0, 695, 1199) | {(x + 200, y + 400) for x, y in patch}))
        self.assertReachable(got)
        inside = {(x, y) for x, y in got if 27 < x < 667 and 72 < y < 1179}
        left, top = min(x for x, _ in inside), min(y for _, y in inside)
        first = min(x for x, _ in patch), min(y for _, y in patch)
        self.assertEqual({(x - left, y - top) for x, y in inside},
                         {(x - first[0], y - first[1]) for x, y in patch})

    def test_page_with_the_top_margin_already_cut_off_stays_in_place(self):
        """What CUPS sends if the queue still has the older PPD."""
        self.assertEqual(self.printed(label({(100, 29)}, height=1129)), {(100, 100)})

    def test_every_label_size_keeps_a_full_page(self):
        # Some labels, and the share of its true size that a full page prints at.
        for size, scale in (((154, 64), .865), ((72, 154), .902), ((72, 72), .847), ((162, 90), .904),
                            ((54, 144), .857), ((118, 252), .917), ((167, 188), .820), ((79, 252), .909),
                            ((167, 252), .918), ((167, 288), .927), ((154, 198), .898), ((82, 248), .912)):
            with self.subTest(size=size):
                w, h = (round(n * 300 / 72) for n in size)
                full = [b"\xff" * ((w + 7) // 8)] * h
                [(length, rows)] = self.labels(raster(page(full, w, size=size)))
                self.assertEqual(length, h)
                wide = max(sum(map(int, f"{int.from_bytes(r, 'big'):b}")) for r in rows.values())
                self.assertLess(wide, w)
                self.assertLess(len(rows), h)
                self.assertAlmostEqual(wide / w, scale, delta=0.004)
                self.assertAlmostEqual(len(rows) / h, scale, delta=0.004)

    def labels(self, data, *args, **kw):
        r = run(data, args, **kw)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout[-2:], b"\x1bE")
        self.assertEqual(r.stdout.count(b"\x1bE"), 1)
        return decode(r.stdout)

    def test_only_the_page_is_printed_at_the_page_length(self):
        for height in (1200, 1033):
            for end in "<>":
                with self.subTest(height=height, end=end):
                    p = page(mono(height, {5: b"\x81", 900: b"\x00\x42"}), 672, end=end)
                    [(length, rows)] = self.labels(raster(p, end=end))
                    self.assertEqual(length, height)
                    self.assertEqual({y: r.rstrip(b"\0") for y, r in rows.items()},
                                     {5: b"\x81", 900: b"\x00\x42"})

    def test_each_page_is_its_own_label(self):
        pages = [page(mono(h, {n: bytes([n])}), 672) for n, h in ((1, 1200), (2, 1200), (3, 600))]
        got = self.labels(raster(*pages))
        self.assertEqual([(l, {y: r[0] for y, r in rows.items()}) for l, rows in got],
                         [(1200, {1: 1}), (1200, {2: 2}), (600, {3: 3})])

    def test_copies(self):
        got = self.labels(raster(page(mono(300, {1: b"\x01"}), 672, copies=3)))
        self.assertEqual(len(got), 3)
        self.assertEqual(got[0], got[2])

    def test_blank_page_still_feeds_a_label(self):
        self.assertEqual(self.labels(raster(page(mono(300, {}), 672))), [(300, {})])

    def test_padding_bits_are_not_printed(self):
        [(_, rows)] = self.labels(raster(page([b"\xff" * 2], 12)))
        self.assertEqual(rows[0][:2], b"\xff\xf0")

    def test_black_and_white_in_other_pixel_formats(self):
        cases = {"8-bit K": (8, K, b"\xff\x00" * 4), "8-bit W": (8, W, b"\x00\xff" * 4),
                 "RGB": (24, RGB, b"\0\0\0\xff\xff\xff" * 4), "1-bit W": (1, W, b"\x55")}
        for name, (bpp, cs, row) in cases.items():
            with self.subTest(name):
                [(_, rows)] = self.labels(raster(page([row], 8, bpp=bpp, cs=cs)))
                self.assertEqual(rows[0].rstrip(b"\0"), b"\xaa")

    def test_label_prints_on_the_chosen_roll(self):
        for name, position, roll in (("automatic", 0, "0"), ("left", 1, "1"), ("right", 2, "2"),
                                     ("unknown", 7, "0")):
            with self.subTest(name):
                r = run(raster(page(mono(300, {1: b"\x01"}), 672, copies=2, roll=position)))
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(rolls(r.stdout), roll + "GGE")

    def test_changing_rolls_feeds_the_finished_label_out_first(self):
        pages = [page(mono(300, {1: b"\x01"}), 672, roll=n) for n in (1, 2, 2, 0)]
        r = run(raster(*pages))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(rolls(r.stdout), "1GE" "2GGE" "0GE")
        self.assertEqual(len(decode(r.stdout)), 4)

    ADDRESS, SHIPPING = "w79h252", "w167h288"  # 30252, 30256

    def test_automatic_uses_the_roll_that_holds_the_label(self):
        a, s, small = self.ADDRESS, self.SHIPPING, "w72h72"
        for loaded, size, roll in (((s, a), (79, 252), "2"), ((s, a), (167, 288), "1"),
                                   ((a, s), (167, 288), "2"), ((a, s), (79, 252), "1"),
                                   ((a, a), (79, 252), "0"), (("None", "None"), (79, 252), "0"),
                                   # Not known to be loaded: a roll nobody described may hold it.
                                   (("None", a), (167, 288), "1"), ((a, "None"), (167, 288), "2"),
                                   (("None", a), (79, 252), "2"),
                                   # Not loaded: the roll it prints largest on, then the smaller label.
                                   ((small, s), (154, 286), "2"), ((s, small), (154, 286), "1"),
                                   ((s, a), (72, 154), "2"), ((a, s), (72, 154), "1")):
            with self.subTest(loaded=loaded, size=size):
                w, h = (round(n * 300 / 72) for n in size)
                r = run(raster(page(mono(h, {100: b"\x01"}, (w + 7) // 8 * 8), w, size=size)), loaded=loaded)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(rolls(r.stdout), roll + "GE")

    def test_chosen_roll_wins_over_the_matching_one(self):
        for position in (1, 2):
            r = run(label({(300, 600)}, roll=position), loaded=(self.ADDRESS, self.ADDRESS))
            self.assertEqual(rolls(r.stdout), f"{position}GE")

    def test_right_roll_setting_changes_nothing_when_the_page_matches(self):
        data = label(box(0, 0, 695, 1199))
        self.assertEqual(run(data, loaded=(self.SHIPPING, self.SHIPPING)).stdout, run(data).stdout)

    def test_page_too_big_for_the_loaded_label_shrinks_onto_it(self):
        """A 2-5/16 x 4 page on a 30252 roll: 329x1050 dots, reach x 18-316 and y 69-1031."""
        [(length, rows)] = self.labels(label(box(0, 0, 695, 1199), roll=2), loaded=("None", self.ADDRESS))
        self.assertEqual(length, 1050)
        dots = {(x + 18, y + 69) for y, r in rows.items() for x in range(672) if r[x // 8] & 0x80 >> x % 8}
        xs, ys = [x for x, _ in dots], [y for _, y in dots]
        self.assertGreaterEqual(min(ys), 69)
        self.assertLessEqual(max(xs), 316)
        self.assertLessEqual(max(ys), 1031)
        w, h = max(xs) - min(xs) + 1, max(ys) - min(ys) + 1
        self.assertGreater(w, 295)
        self.assertAlmostEqual(w / 696, h / 1200, delta=0.002)
        self.assertEqual(dots, box(min(xs), min(ys), max(xs), max(ys)))

    def test_small_page_prints_full_size_on_a_bigger_label(self):
        dots = {(x, y) for x in range(100, 140) for y in range(100, 130)}
        rows = [bytes(sum(0x80 >> i for i in range(8) if (x + i, y) in dots) for x in range(0, 304, 8))
                for y in range(300)]
        data = raster(page(rows, 300, size=(72, 72), roll=1))
        [(length, got)] = self.labels(data, loaded=(self.SHIPPING, "None"))
        self.assertEqual(length, 1200)
        self.assertEqual({(x + LEFT, y + TOP) for y, r in got.items()
                          for x in range(672) if r[x // 8] & 0x80 >> x % 8}, dots)

    def test_unreadable_or_odd_roll_settings_print_as_if_not_set(self):
        data = label({(300, 600)})
        want = run(data).stdout
        for loaded in (("w1h1", "w99999999999h1"), ("", "\0"), ("x" * 5000, "None")):
            with self.subTest(loaded=loaded[0][:9]):
                self.assertEqual(run(data, loaded=loaded).stdout, want)
        env = {**os.environ, "PPD": "/no/such/file"}
        self.assertEqual(subprocess.run([FILTER], input=data, capture_output=True, env=env).stdout, want)

    def test_label_list_is_the_same_everywhere(self):
        """The size list, the two roll settings, and the filter's own table."""
        sizes = {k: text for k, (text, _) in ppd_sizes("PageSize").items()}
        self.assertEqual(len(sizes), 36)
        for keyword in ("PageRegion", "ImageableArea", "PaperDimension", "LeftLabel", "RightLabel"):
            self.assertEqual({k: text for k, (text, _) in ppd_sizes(keyword).items()}, sizes, keyword)
        for k, (_, value) in ppd_sizes("PaperDimension").items():
            self.assertEqual("w{}h{}".format(*value.split()), k)
        with open(os.path.join(ROOT, "src", "macymo_filter.c")) as f:
            table = re.search(r"labels\[\] = \{(.*?)\n\};", f.read(), re.S)[1]
        self.assertEqual({f"w{w}h{h}" for w, h in re.findall(r"\{ *(\d+), *(\d+),", table)}, set(sizes))
        # Each DYMO number leads to one size.
        numbers = re.findall(r"\b\d{5}\b", " ".join(sizes.values()))
        self.assertEqual(len(numbers), len(set(numbers)))
        self.assertIn("30252", sizes[self.ADDRESS])
        self.assertIn("30256", sizes[self.SHIPPING])

    def test_labels_tool_knows_every_label_and_rejects_the_rest(self):
        with tempfile.TemporaryDirectory() as d:
            shutil.copy(os.path.join(ROOT, "ppd", "LW450TT.ppd"), d)
            tool = shutil.copy(os.path.join(ROOT, "installer", "labels.sh"), d)
            go = lambda *a: subprocess.run(["/bin/bash", tool, *a], capture_output=True, text=True)
            self.assertEqual(go("list").stdout.splitlines(), [t for t, _ in ppd_sizes("PageSize").values()])
            for bad in ("12345", "3025", ".*", "", "30256;x"):
                r = go("set", "left", bad)
                self.assertEqual(r.returncode, 1, bad)
                self.assertIn("label", r.stderr)

    def test_full_page_fits_on_every_label(self):
        for name in ppd_sizes("PageSize"):
            with self.subTest(name):
                size = tuple(map(int, re.findall(r"\d+", name)))
                w, h = (round(n * 300 / 72) for n in size)
                [(length, rows)] = self.labels(raster(page([b"\xff" * ((w + 7) // 8)] * h, w, size=size)))
                self.assertAlmostEqual(length, h, delta=1)
                self.assertTrue(rows)
                self.assertLess(max(rows), h)

    @unittest.skipUnless(os.path.exists("/usr/sbin/cupsfilter"), "needs macOS")
    def test_print_dialog_choice_reaches_the_printer(self):
        """Through macOS's own conversion, with the PPD people install."""
        for options, want in (((), "0GGGE"), (("InputSlot=Auto",), "0GGGE"),
                              (("InputSlot=Left",), "1GGGE"), (("InputSlot=Right",), "2GGGE"),
                              (("AP_FIRSTPAGE_InputSlot=Left", "InputSlot=Right"), "1GE2GGE")):
            with self.subTest(options), tempfile.NamedTemporaryFile(suffix=".pdf") as f:
                f.write(pdf(3))
                f.flush()
                r = subprocess.run(["/usr/sbin/cupsfilter", "-p", os.path.join(ROOT, "ppd", "LW450TT.ppd"),
                                    "-m", "application/vnd.cups-raster", "-o", "PageSize=w167h288",
                                    *(a for o in options for a in ("-o", o)), f.name],
                                   capture_output=True, timeout=60)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(rolls(run(r.stdout).stdout), want)

    @unittest.skipUnless(os.path.exists("/usr/sbin/cupsfilter"), "needs macOS")
    def test_wide_page_prints_whole(self):
        """macOS crops a sideways page unless the queue asks it to fit the label,
        so this uses the defaults install.sh gives the queue."""
        with open(os.path.join(ROOT, "installer", "install.sh")) as f:
            defaults = re.findall(r"-o (\S+)-default=(\S+)", f.read())
        # Four bars near the ends of a 4" wide page, each a different length.
        bars = " ".join(f"{x} 40 6 {n} re f" for x, n in ((20, 20), (90, 40), (190, 60), (262, 80)))
        for extra in ((), ("landscape",)):
            with self.subTest(extra), tempfile.NamedTemporaryFile(suffix=".pdf") as f:
                f.write(pdf(1, (288, 167), bars))
                f.flush()
                options = [f"{k}={v}" for k, v in defaults] + list(extra)
                r = subprocess.run(["/usr/sbin/cupsfilter", "-p", os.path.join(ROOT, "ppd", "LW450TT.ppd"),
                                    "-m", "application/vnd.cups-raster", "-o", "PageSize=w167h288",
                                    *(a for o in options for a in ("-o", o)), f.name],
                                   capture_output=True, timeout=60)
                self.assertEqual(r.returncode, 0, r.stderr)
                dots = self.printed(r.stdout)
                ink = [sum(1 for _, y in dots if y == row) for row in range(HEIGHT)]
                found = [max(g) for black, g in
                         ((k, list(v)) for k, v in itertools.groupby(ink, bool)) if black]
                # 20 to 80 points at 300 dpi, along the 4" side in either direction.
                self.assertEqual([round(n / 300 * 72 / 20) for n in min(found, found[::-1])], [1, 2, 3, 4])

    def test_raster_given_as_a_file_name(self):
        """CUPS does this when a raster file is printed directly."""
        with tempfile.NamedTemporaryFile() as f:
            f.write(raster(page(mono(300, {1: b"\x01"}), 672)))
            f.flush()
            self.assertEqual(len(self.labels(b"", "1", "user", "title", "1", "", f.name)), 1)

    def test_bad_input_fails_with_a_reason(self):
        good = raster(page(mono(300, {1: b"\x01"}), 672))
        huge = raster(page([b"\0" * 84], 0xFFFFFFFF))
        for name, data in {"empty": b"", "not raster": b"x" * 4000,
                           "cut short": good[:-50], "absurd width": huge,
                           "absurd length": raster(page([b"\0" * 84], 672, size=(0, 0xFFFFFFFF)))}.items():
            with self.subTest(name):
                r = run(data)
                self.assertNotEqual(r.returncode, 0)
                self.assertIn(b"ERROR:", r.stderr)


if __name__ == "__main__":
    unittest.main()
