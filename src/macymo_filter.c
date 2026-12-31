/*
 * MacYMO: a CUPS raster filter for the DYMO LabelWriter 450 Twin Turbo.
 * Turns each page macOS sends into the commands the printer prints from.
 *
 * Usage (CUPS calls it like this; the file name is optional):
 *   macymo-filter job user title copies options [file]
 *
 * Build:
 *   cc -O2 -o macymo-filter macymo_filter.c -lcups
 *
 * SPDX-License-Identifier: MIT
 */
#include <cups/raster.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define HEAD_DOTS  672
#define HEAD_BYTES (HEAD_DOTS / 8)
#define MAX_WIDTH  4096 /* far wider than any LabelWriter */
#define GAP        24   /* dots, 2 mm: wider than the bars of any code worth shrinking */

/* The strips along each label's edges that the head can't reach, in points.
 * From DYMO's published PPD for the LabelWriter 450 Twin Turbo. Ruler prints
 * confirm the top of the 4" label (167x288); the rest is not measured. */
static const struct label { unsigned w, h; double left, bottom, right, top; } labels[] = {
    { 79, 252,  4.32,  4.32,  2.88, 16.56},
    {167, 252,  4.08,  4.32,  2.88, 16.32},
    {167, 288,  4.08,  4.32,  2.88, 16.80},
    {154, 198,  4.08,  4.32,  2.88, 15.84},
    { 82, 248,  4.32,  4.32,  2.88, 14.40},
    {154,  64,  0.00,  4.32,  2.88,  4.32},
    {102, 252,  4.32,  4.32,  2.88, 16.08},
    {154, 286,  4.32,  4.32,  2.88, 15.36},
    { 54, 424,  2.88,  4.32,  2.88, 15.84},
    {131, 221,  4.08,  4.32,  2.88, 15.84},
    { 57, 248,  0.00,  4.32,  2.88, 15.84},
    { 54, 144,  4.08,  4.32,  2.88, 16.32},
    { 72,  72,  4.08,  4.32,  2.88,  6.72},
    {162,  90,  2.88,  4.32,  2.88,  4.32},
    { 73,  86,  0.00,  4.32,  2.88,  4.32},
    { 72, 154,  4.08,  4.32,  2.88,  6.48},
    {118, 252,  4.08,  4.32,  2.88, 16.56},
    { 54, 203,  4.08,  4.32,  2.88, 15.84},
    { 54, 180,  4.08,  4.32,  2.88, 16.32},
    { 36, 136,  4.08,  4.32,  2.88, 16.32},
    { 72, 108,  4.08,  4.32,  2.88, 16.32},
    { 65,  90,  5.04,  4.32,  2.88, 16.32},
    {168, 252,  0.00,  4.32,  5.76, 26.88},
    {144, 169,  4.32,  4.32,  2.88, 15.84},
    { 71, 144,  0.00, 85.44,  2.88,  4.32},
    {144, 252,  8.64,  4.32,  2.88, 26.88},
    { 80, 144,  8.64,  4.32,  2.88, 22.56},
    {162, 504,  4.08,  4.32,  2.88, 15.84},
    {167, 540,  4.08,  4.32,  2.88, 15.84},
    {167, 756,  4.08,  4.32,  2.88, 15.84},
    {167, 188,  4.08, 17.04,  5.04, 16.80},
    {176, 292,  0.00,  4.32, 14.16, 26.88},
    {112, 126,  4.32, 18.00,  9.12, 15.84},
    { 36, 144,  2.88,  4.32,  2.88, 16.08},
    {108, 539,  4.08,  4.32,  2.88, 15.84},
    {167, 539,  4.08,  4.32,  2.88, 15.84},
};

static void put(FILE *out, const char *bytes, size_t n) { fwrite(bytes, 1, n, out); }

static const struct label *find_label(unsigned w, unsigned h) {
    for (size_t i = 0; i < sizeof labels / sizeof *labels; i++)
        if (labels[i].w == w && labels[i].h == h) return &labels[i];
    return NULL;
}

/* Reads which label is on the left (1) and right (2) roll from the queue's
 * PPD. A roll that isn't set stays NULL. */
static void read_rolls(const struct label *rolls[3]) {
    const char *path = getenv("PPD");
    FILE *ppd = path ? fopen(path, "r") : NULL;
    if (!ppd) return;
    char line[256];
    unsigned w, h;
    while (fgets(line, sizeof line, ppd)) {
        if (sscanf(line, "*DefaultLeftLabel: w%5uh%5u", &w, &h) == 2) rolls[1] = find_label(w, h);
        if (sscanf(line, "*DefaultRightLabel: w%5uh%5u", &w, &h) == 2) rolls[2] = find_label(w, h);
    }
    fclose(ppd);
}

/* How much of its true size the page keeps on a label, at most 1. */
static double fit(const cups_page_header2_t *h, const struct label *l) {
    double x = (double)l->w / h->PageSize[0], y = (double)l->h / h->PageSize[1];
    double scale = x < y ? x : y;
    return scale < 1 ? scale : 1;
}

/* Picks the roll, as ESC q wants it: 1 left, 2 right, 0 either. The print
 * dialog's choice comes first (the PPD sets MediaPosition). On Automatic it is
 * the roll with the page's label, then one whose label isn't set, then the one
 * the page prints largest on, then the smaller label. */
static int pick_roll(const cups_page_header2_t *h, const struct label *const rolls[3]) {
    if (h->MediaPosition == 1 || h->MediaPosition == 2) return (int)h->MediaPosition;
    const struct label *left = rolls[1], *right = rolls[2];
    const struct label *page = find_label(h->PageSize[0], h->PageSize[1]);
    if (left == right || !h->PageSize[0] || !h->PageSize[1]) return 0;
    if (page && page == left) return 1;
    if (page && page == right) return 2;
    if (!left) return 1;
    if (!right) return 2;
    double l = fit(h, left), r = fit(h, right);
    if (l != r) return l > r ? 1 : 2;
    return left->w * left->h <= right->w * right->h ? 1 : 2;
}

/* Wakes the printer and resets it to a known state. */
static void start_job(FILE *out, int roll) {
    char sync[156];
    memset(sync, 0x1B, sizeof sync);
    put(out, sync, sizeof sync);
    fprintf(out, "\033q%d", roll);
    put(out, sync, sizeof sync);
    put(out, "\033Q\0\0" "\033B\0" "\033h" "\033e", 11);
    fprintf(out, "\033q%d", roll);
    put(out, "\033A\033A\033A\033A\033A", 10);
}

static void end_job(FILE *out) {
    put(out, "\033A\033A\033A\033A\033E", 10);
}

/* The whole label in dots. CUPS leaves the margins out of the raster, so this
 * can be more than cupsHeight. */
static unsigned long long label_length(const cups_page_header2_t *h) {
    unsigned long long n = (unsigned long long)h->PageSize[1] * h->HWResolution[1] / 72;
    return n > h->cupsHeight ? n : h->cupsHeight;
}

/* Returns why the page can't be printed, or NULL if it can. */
static const char *page_problem(const cups_page_header2_t *h) {
    unsigned bpp = h->cupsBitsPerPixel;
    switch (h->cupsColorSpace) {
    case CUPS_CSPACE_K: case CUPS_CSPACE_W: case CUPS_CSPACE_SW:
        if (bpp != 1 && bpp != 8) return "unsupported bits per pixel";
        break;
    case CUPS_CSPACE_RGB: case CUPS_CSPACE_SRGB: case CUPS_CSPACE_ADOBERGB:
        if (bpp != 24) return "unsupported bits per pixel";
        break;
    default:
        return "unsupported color space";
    }
    if (h->cupsColorOrder != CUPS_ORDER_CHUNKED) return "unsupported color order";
    /* ESC L holds the label length in 16 bits. */
    if (!h->cupsWidth || !h->cupsHeight || h->cupsWidth > MAX_WIDTH || label_length(h) > 0xFFFF)
        return "page size out of range";
    if (h->cupsBytesPerLine < (h->cupsWidth * bpp + 7) / 8 || h->cupsBytesPerLine > 0x100000)
        return "bad line length";
    return NULL;
}

static int is_ink(const cups_page_header2_t *h, const unsigned char *line, unsigned x) {
    int black = h->cupsColorSpace == CUPS_CSPACE_K; /* high values are ink */
    if (h->cupsBitsPerPixel == 1)
        return ((line[x / 8] >> (7 - x % 8)) & 1) == black;
    if (h->cupsBitsPerPixel == 8)
        return (line[x] >= 128) == black;
    return (line[x * 3] + line[x * 3 + 1] + line[x * 3 + 2]) / 3 < 128;
}

/* Reads the page as one byte per dot, 1 for ink. */
static const char *read_page(cups_raster_t *ras, const cups_page_header2_t *h,
                             unsigned char *page) {
    const char *problem = NULL;
    unsigned char *line = malloc(h->cupsBytesPerLine);
    if (!line) return "out of memory";
    for (unsigned y = 0; y < h->cupsHeight && !problem; y++) {
        if (cupsRasterReadPixels(ras, line, h->cupsBytesPerLine) != h->cupsBytesPerLine)
            problem = "the page is cut short";
        else
            for (unsigned x = 0; x < h->cupsWidth; x++)
                *page++ = is_ink(h, line, x);
    }
    free(line);
    return problem;
}

/* Along one axis: the ink runs from ink to ink + size on the page, and the
 * head reaches from lo to hi. */
struct axis { int ink, size, lo, hi, out, at; };

/* Slides the ink inside the head's reach, moving it no further than needed. */
static void place(struct axis *a) {
    a->at = a->ink + (a->size - a->out) / 2;
    if (a->at + a->out > a->hi) a->at = a->hi - a->out;
    if (a->at < a->lo) a->at = a->lo;
}

/* Chooses where each of the n lines goes when they are squeezed into out
 * lines. A line that has to go is merged into the one before it, so no ink is
 * lost. Lines come first out of stretches longer than GAP where nothing
 * changes, mostly blank space, each giving up its share. That leaves barcodes
 * and text alone if there is enough of it. The rest are picked evenly along
 * the page, each time the line most like its neighbour, and then the one in
 * the widest bar or gap, so thin strokes and thin gaps survive.
 * dots[i * step + j * across] is dot j of line i. */
static int *squeeze(const unsigned char *dots, int n, int out,
                    size_t step, int count, size_t across) {
    int *to = calloc(4 * (size_t)n, sizeof(int)), *diff = to + n, *run = diff + n, *left = run + n;
    if (!to) return NULL;
    for (int i = 1; i < n; i++)
        for (int j = 0; j < count; j++)
            diff[i] += dots[i * step + j * across] != dots[(i - 1) * step + j * across];

    long long gone = n - out, spare = 0, seen = 0, cut = 0;
    for (int i = 0, end; i < n; i = end) {
        for (end = i + 1; end < n && !diff[end]; end++) {}
        for (int j = i; j < end; j++) run[j] = end - i;
        if (end - i > GAP) spare += end - i - GAP;
    }
    long long take = gone < spare ? gone : spare;

    /* From here to[i] is 1 if line i is merged into the one before it. */
    int lines = 0;
    for (int i = 0; i < n; i += run[i]) {
        if (run[i] > GAP) seen += run[i] - GAP;
        for (int j = i; j < i + run[i]; j++) {
            if (j > i && spare && cut < take * seen / spare) { to[j] = 1; cut++; }
            else left[lines++] = j;
        }
    }
    gone -= take;
    for (int k = 0, next = 1; k < gone; k++) {
        int end = 1 + (int)((k + 1LL) * (lines - 1) / gone), best = left[next];
        for (; next < end; next++) {
            int i = left[next];
            if (diff[i] < diff[best] || (diff[i] == diff[best] && run[i] > run[best])) best = i;
        }
        to[best] = 1;
    }

    to[0] = 0;
    for (int i = 1; i < n; i++) to[i] = to[i - 1] + !to[i];
    return to;
}

/* Writes one label. The page prints at its true size and place when the head
 * can reach all of its ink; otherwise the ink is slid, or if it is too big
 * shrunk evenly, until it can. loaded is the label on the roll, or NULL to
 * take it that the roll holds what the page was made for. */
static const char *render_page(const cups_page_header2_t *h, const unsigned char *page,
                               const struct label *loaded, FILE *out) {
    int width = (int)h->cupsWidth, height = (int)h->cupsHeight, length = (int)label_length(h);
    /* A queue with an older PPD leaves the top margin out of the raster. */
    int cut = length - height;
    double dx = h->HWResolution[0] / 72.0, dy = h->HWResolution[1] / 72.0;
    const struct label *made_for = find_label(h->PageSize[0], h->PageSize[1]);
    int across = width; /* the label's width; the page's own is width */
    if (loaded && loaded != made_for) {
        across = (int)(loaded->w * dx + 0.5);
        length = (int)(loaded->h * dy);
    } else loaded = made_for;

    int x0 = width, x1 = -1, y0 = height, y1 = -1;
    for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++)
            if (page[(size_t)y * width + x]) {
                if (x < x0) x0 = x;
                if (x > x1) x1 = x;
                if (y < y0) y0 = y;
                y1 = y;
            }

    fprintf(out, "\033L%c%c", length >> 8, length & 0xFF);
    if (y1 < 0) { put(out, "\033G", 2); return NULL; }

    struct label m = {0};
    if (loaded) m = *loaded;
    struct axis ax = {.ink = x0, .size = x1 - x0 + 1, .lo = (int)(m.left * dx),
                      .hi = across - (int)(m.right * dx + 0.999)};
    struct axis ay = {.ink = y0 + cut, .size = y1 - y0 + 1, .lo = (int)(m.top * dy),
                      .hi = length - (int)(m.bottom * dy + 0.999)};
    if (ax.hi > ax.lo + HEAD_DOTS) ax.hi = ax.lo + HEAD_DOTS;
    if (ax.hi <= ax.lo || ay.hi <= ay.lo) return "page size out of range";

    double scale = 1, sx = (double)(ax.hi - ax.lo) / ax.size, sy = (double)(ay.hi - ay.lo) / ay.size;
    if (sx < scale) scale = sx;
    if (sy < scale) scale = sy;
    ax.out = (int)(ax.size * scale + 0.5);
    ay.out = (int)(ay.size * scale + 0.5);
    if (!ax.out) ax.out = 1;
    if (!ay.out) ay.out = 1;
    place(&ax);
    place(&ay);
    if (scale < 1 || ax.at != ax.ink || ay.at != ay.ink)
        fprintf(stderr, "DEBUG: MacYMO moved the page %+d,%+d dots at %.1f%% to clear the label's edges\n",
                ax.at - ax.ink, ay.at - ay.ink, scale * 100);

    const unsigned char *ink = page + (size_t)y0 * width + x0;
    int *tx = squeeze(ink, ax.size, ax.out, 1, ay.size, width);
    int *ty = squeeze(ink, ay.size, ay.out, width, ax.size, 1);
    int skip = ay.at - ay.lo;
    for (int y = 0; tx && ty && y < ay.size;) {
        unsigned char row[HEAD_BYTES] = {0};
        for (int to = ty[y]; y < ay.size && ty[y] == to; y++)
            for (int x = 0; x < ax.size; x++)
                if (ink[(size_t)y * width + x]) {
                    int dot = ax.at - ax.lo + tx[x];
                    row[dot / 8] |= 0x80 >> (dot % 8);
                }

        int first = 0, last = HEAD_BYTES - 1;
        while (first < HEAD_BYTES && !row[first]) first++;
        if (first == HEAD_BYTES) { skip++; continue; }
        while (!row[last]) last--;

        for (; skip > 255; skip -= 255) put(out, "\033f\001\377", 4);
        if (skip) fprintf(out, "\033f\001%c", skip);
        skip = 0;
        fprintf(out, "\033B%c\033D%c\026", first, last - first + 1);
        fwrite(row + first, 1, (size_t)(last - first + 1), out);
    }
    put(out, "\033G", 2);
    const char *problem = tx && ty ? NULL : "out of memory";
    free(tx);
    free(ty);
    return problem;
}

int main(int argc, char *argv[]) {
    /* CUPS passes a file name when a raster file is printed directly. */
    int fd = 0;
    if (argc > 6 && (fd = open(argv[6], O_RDONLY)) < 0) {
        perror("ERROR: MacYMO can't open the print file");
        return 1;
    }

    cups_raster_t *ras = cupsRasterOpen(fd, CUPS_RASTER_READ);
    cups_page_header2_t h;
    const char *problem = NULL;
    unsigned pages = 0;
    int roll = 0;
    const struct label *rolls[3] = {NULL, NULL, NULL};
    read_rolls(rolls);

    while (!problem && ras && cupsRasterReadHeader2(ras, &h)) {
        if ((problem = page_problem(&h))) break;

        /* Render the whole page first: it may be printed more than once, and
         * a page that is cut short must not reach the printer. */
        char *esc = NULL;
        size_t len = 0;
        unsigned char *page = malloc((size_t)h.cupsWidth * h.cupsHeight);
        FILE *mem = open_memstream(&esc, &len);
        if (!page || !mem) { problem = "out of memory"; break; }
        int last = roll;
        roll = pick_roll(&h, rolls);
        /* Either roll: they hold the same label, or neither is set. */
        const struct label *loaded = rolls[roll ? roll : 1];
        if (!roll && rolls[1] != rolls[2]) loaded = NULL;
        if (!(problem = read_page(ras, &h, page))) problem = render_page(&h, page, loaded, mem);
        if (fclose(mem) && !problem) problem = "out of memory";
        if (!problem) {
            unsigned copies = h.NumCopies ? h.NumCopies : 1;
            if (!pages++) start_job(stdout, roll);
            /* Feed the last label out before leaving its roll. */
            else if (roll != last) fprintf(stdout, "\033E\033q%d", roll);
            for (unsigned c = 0; c < copies; c++) fwrite(esc, 1, len, stdout);
            fprintf(stderr, "PAGE: %u %u\n", pages, copies);
            fprintf(stderr, "DEBUG: MacYMO page %u: %ux%u points, %ux%u dots, %zu bytes, roll %d, "
                    "its label %ux%u\n", pages, h.PageSize[0], h.PageSize[1], h.cupsWidth,
                    h.cupsHeight, len, roll, loaded ? loaded->w : 0, loaded ? loaded->h : 0);
        }
        free(esc);
        free(page);
    }

    if (pages) end_job(stdout);
    else if (!problem) problem = "no pages found in the raster data";
    if (fflush(stdout) || ferror(stdout)) problem = "can't send data to the printer";
    if (problem) fprintf(stderr, "ERROR: MacYMO: %s\n", problem);
    if (ras) cupsRasterClose(ras);
    return problem != NULL;
}
