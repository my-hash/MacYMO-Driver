# MacYMO

A free, open-source macOS printer driver for the **DYMO LabelWriter 450 Twin
Turbo**. It runs natively on Apple silicon and prints from any Mac app, over
USB or through DYMO's network print server.

## Why it exists

MacYMO was made to address shortcomings in DYMO's own Mac software,
and to give the LabelWriter 450 Twin Turbo a small driver that is native to Apple silicon and
doesn't depend on Rosetta or a companion app.

DYMO has since released an Apple silicon build of DYMO Connect. MacYMO is for
people who would rather have:

- **Just a driver.** The printer shows up in the normal macOS print dialog.
  No background app.
- **Nothing cut off.** The print head can't reach the edges of a label. MacYMO
  moves or shrinks a page that runs into them, so no part of it is lost.
- **Network printing** through the DYMO LabelWriter Print Server.
- **Source code** you can read, build and change.

## Install

You need macOS 13 or later.

1. Download the DMG from [Releases](../../releases/latest) and open it.
2. Open **Install MacYMO**.
3. Choose how the printer is connected, and enter your Mac password when asked.
4. Print from any app and choose **MacYMO**.

To remove it, open **Install MacYMO** again and choose **Remove MacYMO from
this Mac**.

## Connecting the printer

### USB

Connect the printer to the Mac, turn it on, and choose **USB cable** in the
installer. It finds the printer by itself.

### DYMO LabelWriter Print Server (model 1750630)

The print server is a small box that puts a USB LabelWriter on your network, so
any Mac on that network can print to it.

1. Plug the printer into the print server's USB port, connect the print server
   to your network, and turn both on.
2. Find the print server's IP address in your router's list of devices.
3. Reserve that address in your router. If it changes, printing stops until you
   run the installer again.
4. Choose **DYMO LabelWriter Print Server** in the installer and enter the
   address.

MacYMO sends labels straight to the print server on TCP port 9100. That
connection has no password or encryption, so keep it on a network you trust.

**Moved the printer from USB to the print server, or back?** Run the installer
again and pick the new connection. A printer still set to the old connection
shows as offline and prints nothing.

## Labels

Pick the size that matches your roll in the print dialog. Sizes are width by
length in points (72 to an inch), as they appear in the driver:

| Size | Size | Size | Size |
|---|---|---|---|
| 54 × 144 | 72 × 72 | 72 × 154 | 79 × 252 |
| 82 × 248 | 118 × 252 | 154 × 64 | 154 × 198 |
| 162 × 90 | 167 × 188 | 167 × 252 | 167 × 288 (default) |

### What happens at the edges

On the 167 × 288 label (2 5/16" × 4"), the head misses about 6 mm at the top
and 1 to 2 mm on the other sides. MacYMO handles it like this:

- A page that stays clear of the edges prints exactly as sent.
- A page that runs into an edge is moved clear of it, at full size.
- A page too big for that is shrunk evenly, to about 93% on the 167 × 288 label
  and 82% to 92% on the others. Blank space shrinks first.

## What has been tested

| | Status |
|---|---|
| 167 × 288 label, through the print server, Apple silicon, macOS 26 | Printed and checked |
| USB | Printed with an earlier version; this version not yet printed over USB |
| The other 11 label sizes | Software tests only |
| Intel Macs | Included in the build, not tested |
| Other LabelWriter models | Not supported |

All printing was tested on a US model of the LabelWriter 450 Twin Turbo, with
DYMO 30256 shipping labels (2 5/16" × 4").

**Using a European or other international printer?** If something doesn't print
correctly, please [open a bug report](../../issues) and I'll see if I can
address it. Include your printer model, the country it was sold in, the label
number, your macOS version, and whether you use USB or the print server.

### Known limits

- Small QR codes (squares of 3 dots, 0.25 mm, or less) may not scan if the page
  has to shrink and has no blank space to give up. Keep those labels clear of
  the edges.
- Use the 300 DPI setting. At 300x600 DPI the driver sends a label twice as
  long as it should, and that setting has not been tried on a printer.
- The Print Quality and Print Density settings have no effect yet.
- You can't choose between the left and right roll yet.
- If a wide label comes out sideways, choose landscape in the print dialog.
- macOS warns that printer drivers like this one will stop working in a future
  version. They still work in macOS 26.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`).

```sh
python3 tests/test_filter.py   # checks the driver, no printer needed
scripts/build-dmg.sh           # builds build/MacYMO-1.1.0.dmg
```

| Folder | What's in it |
|---|---|
| `src/` | The driver: turns each page into printer commands |
| `ppd/` | Label sizes and settings shown in the print dialog |
| `installer/` | The installer and uninstaller |
| `tests/` | Tests |

## License

[MIT](LICENSE). MacYMO is an independent project. It is not made, endorsed or
supported by DYMO or Newell Brands. DYMO and LabelWriter are trademarks of
their owners, used here only to say which hardware MacYMO works with.
