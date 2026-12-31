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
  Nothing runs in the background unless you add the
  [server for websites](#printing-from-websites).
- **Nothing cut off.** The print head can't reach the edges of a label. MacYMO
  moves or shrinks a page that runs into them, so no part of it is lost.
- **Network printing** through the DYMO LabelWriter Print Server.
- **Source code** you can read, build and change.

## Install

You need macOS 13 or later.

> **This page describes version 1.2.0, which isn't in Releases yet.** The download
> there is 1.1.0: it has 12 label sizes, and no roll choice, MacYMO Labels or
> server for websites. To use 1.2.0 now, [build it yourself](#build-it-yourself).

1. Download the DMG from [Releases](../../releases/latest) and open it.
2. Open **Install MacYMO**.
3. Choose how the printer is connected, and enter your Mac password when asked.
4. Say whether you also want to
   [print from websites](#printing-from-websites). Most people don't need it.
5. Print from any app and choose **MacYMO**.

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

The installer adds **MacYMO Labels** to your Applications folder. Open it whenever
you change a roll, and pick the DYMO number of the new label. The number is on the
back of the labels and on the box. MacYMO can't detect which label is loaded, so
keep this up to date.

In the print dialog, pick the size of the label you want. **Label Roll** can stay
on Automatic:

- MacYMO prints on the roll that holds that label.
- If neither roll has it, MacYMO uses the one the page prints largest on, and
  shrinks the page to fit. Nothing is cut off, but small barcodes may not scan.
- If a roll isn't set, MacYMO assumes it holds the size you picked.

If you pick the left or right roll yourself, the page is fitted to that roll's
label in the same way.

<details><summary>All 36 label sizes</summary>

| DYMO number | Label | Width × length, inches |
|---|---|---|
| 30252, 30320, 99010 | Address | 1-1/8 × 3-1/2 |
| 30253 | Address 2-up | 2-5/16 × 3-1/2 |
| 30256, 30364, 30857 | Shipping | 2-5/16 × 4 |
| 30258, 30324, 99015 | Diskette | 2-1/8 × 2-3/4 |
| 30277 | File Folder 2-up | 1-1/8 × 3-7/16 |
| 30299, 11351 | Jewelry 2-up | 2-1/8 × 7/8 |
| 30321, 99012 | Large Address | 1-4/10 × 3-1/2 |
| 30323, 99014 | Shipping | 2-1/8 × 4 |
| 30325 | Video Spine | 3/4 × 5-7/8 |
| 30326 | Video Top | 1-4/5 × 3-1/10 |
| 30327 | File Folder | 9/16 × 3-7/16 |
| 30330, 11355 | Return Address | 3/4 × 2 |
| 30332, 30333, 11353 | Square | 1 × 1 |
| 30334, 11354 | Multi-Purpose | 2-1/4 × 1-1/4 |
| 30335 | Multi-Purpose 4-up | 1 × 1-3/16 |
| 30336, 11352 | Multi-Purpose | 1 × 2-1/8 |
| 30337, 11356 | Cassette or Badge | 1-5/8 × 3-1/2 |
| 30339 | 8mm Video 2-up | 3/4 × 2-13/16 |
| 30345 | Multi-Purpose | 3/4 × 2-1/2 |
| 30346 | Multi-Purpose | 1/2 × 1-7/8 |
| 30347 | Multi-Purpose | 1 × 1-1/2 |
| 30348 | Multi-Purpose | 9/10 × 1-1/4 |
| 30365 | Name Badge Card | 2-5/16 × 3-1/2 |
| 30370 | Zip Disk | 2 × 2-5/16 |
| 30373 | Price Tag | 1 × 2 |
| 30374 | Appointment Card | 2 × 3-1/2 |
| 30376 | Hanging File Insert | 1-1/8 × 2 |
| 30383 | Postage 3-Part | 2-1/4 × 7 |
| 30384 | Postage 2-Part | 2-5/16 × 7-1/2 |
| 30387 | Postage | 2-5/16 × 10-1/2 |
| 30854, 14681 | CD | 2-5/16 × 2-5/8 |
| 30856 | Badge Card | 2-7/16 × 4-1/16 |
| 30886 | CD | 1-9/16 × 1-3/4 |
| 99017 | Suspension File | 1/2 × 2 |
| 99018 | Small Lever Arch | 1-1/2 × 7-1/2 |
| 99019 | Large Lever Arch | 2-5/16 × 7-1/2 |

</details>

### What happens at the edges

On the 30256 label (2 5/16" × 4"), the head misses about 6 mm at the top
and 1 to 2 mm on the other sides. MacYMO handles it like this:

- A page that stays clear of the edges prints exactly as sent.
- A page that runs into an edge is moved clear of it, at full size.
- A page too big for that is shrunk evenly, to about 93% on the 30256 label.
  Other labels differ. Blank space shrinks first.

## Printing from websites

Some websites, such as shipping and inventory tools, print labels through DYMO's
own software. The **MacYMO server** takes its place. It is optional, and works
with a USB printer or the print server. Printing from apps doesn't need it.

To add it, answer **Yes, Add the Server** in the installer. macOS then asks you to
approve a certificate, because browsers only talk to a server they trust.
**Expect to enter your Mac password up to 3 times for this**: once to approve the
new certificate, and again while certificates from older versions are removed. That
is on top of the password for the driver itself.

The certificate is made on your Mac, works only for your Mac, and is trusted only for
your user account. It lasts a little over two years; run the installer again to
renew it.

**MacYMO Server** in your Applications folder puts an icon in the menu bar: green
when websites can print, red when the server is stopped.

- Only your own Mac can reach the server. Any website open in your browser can
  send it labels, as with DYMO's software. Your browser may ask you first.
- A website's label goes to the roll that holds that size, unless the website
  picks a roll.
- Text that is too big for its space shrinks. If something can't be printed whole,
  nothing prints and the website gets the reason.
- It prints text, addresses, pictures, lines, boxes, and these barcodes: Code 128,
  Code 39, Codabar, EAN-8, EAN-13, UPC-A, ITF, QR and PDF417. Counters, dates,
  curved text and tape labels are not supported.
- It uses the same port as DYMO Connect (41951), so only one of them can run.

## What has been tested

| | Status |
|---|---|
| 30256 and 30252 labels, one on each roll, through the print server, Apple silicon, macOS 26 | Printed and checked |
| MacYMO server | Printed one 30252 label from a test page that uses DYMO's JavaScript library, through the print server. Other websites and label designs not tried yet |
| USB | Printed with an earlier version; this version not yet printed over USB |
| The other 34 label sizes | Software tests only |
| Intel Macs | Included in the build, not tested |
| Other LabelWriter models | Not supported |

All printing was tested on a US model of the LabelWriter 450 Twin Turbo, with
DYMO 30256 shipping labels (2 5/16" × 4") and 30252 address labels
(1 1/8" × 3 1/2").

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
- macOS warns that printer drivers like this one will stop working in a future
  version. They still work in macOS 26.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`).

```sh
python3 tests/test_filter.py   # checks the driver, no printer needed
python3 tests/test_server.py   # checks the server, prints nothing
scripts/build-dmg.sh           # builds build/MacYMO-1.2.0.dmg
```

| Folder | What's in it |
|---|---|
| `src/` | The driver: turns each page into printer commands |
| `ppd/` | Label sizes and settings shown in the print dialog |
| `installer/` | The installer and uninstaller |
| `server/` | The optional server for websites, and its menu bar app |
| `tests/` | Tests |

## License

[MIT](LICENSE). MacYMO is an independent project. It is not made, endorsed or
supported by DYMO or Newell Brands. DYMO and LabelWriter are trademarks of
their owners, used here only to say which hardware MacYMO works with.
