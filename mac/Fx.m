#import "Fx.h"
#import <CoreText/CoreText.h>

/* Port of the Windows effects (win/NameFx.cs, win/Glow.cs, win/Motion.cs). Coordinates are points in a flipped view;
   the light buffers work in device pixels. Particle textures: Kenney "Particle Pack" (CC0, kenney.nl). */

int levelNeed(int L) {
    int h = 0;
    for (int i = 1; i <= L; i++) h += MIN(10, i);
    return h;
}

int levelOf(long long secs) {
    int L = 0;
    while (L < 100 && secs >= (long long)levelNeed(L + 1) * 3600) L++;
    return L;
}

NSString *levelBadge(int L) { return L >= 100 ? @"LV MAX" : [NSString stringWithFormat:@"LV %d", L]; }

typedef struct { float r, g, b; } C3;
static C3 rgb(int r, int g, int b) { return (C3){ r / 255.f, g / 255.f, b / 255.f }; }
static const C3 WHITE = { 1, 1, 1 };

static C3 mix(C3 a, C3 b, float k) {
    return (C3){ a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k };
}

static C3 hue(float h, float s, float v) {
    h = fmodf(fmodf(h, 360) + 360, 360) / 60.f;
    int i = (int)h;
    float f = h - i, p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    switch (i) {
        case 0: return (C3){ v, t, p };
        case 1: return (C3){ q, v, p };
        case 2: return (C3){ p, v, t };
        case 3: return (C3){ p, q, v };
        case 4: return (C3){ t, p, v };
        default: return (C3){ v, p, q };
    }
}

static float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

static CGColorRef cgColor(C3 c, float a) {
    return CGColorCreateSRGB(clamp01(c.r), clamp01(c.g), clamp01(c.b), clamp01(a));
}

static int tierOf(int L) { return L <= 0 ? 0 : L < 5 ? 1 : L < 10 ? 2 : L >= 100 ? 12 : L / 10 + 2; }

static float tierProgress(int L) {
    return L >= 100 ? 1 : L < 5 ? (L - 1) / 3.f : L < 10 ? (L - 5) / 4.f : (L % 10) / 9.f;
}

static const C3 FG = { 242 / 255.f, 242 / 255.f, 242 / 255.f }, MIDC = { 168 / 255.f, 168 / 255.f, 168 / 255.f },
    BG = { 17 / 255.f, 17 / 255.f, 17 / 255.f };
static C3 tierColor(int tier, float t) {
    switch (tier) {
        case 1: return rgb(216, 222, 232);
        case 2: return rgb(94, 224, 122);
        case 3: return rgb(90, 168, 255);
        case 4: return rgb(180, 107, 255);
        case 5: return rgb(255, 138, 30);
        case 6: return rgb(255, 58, 74);
        case 7: return rgb(69, 227, 255);
        case 8: return rgb(170, 90, 255);
        case 9: return rgb(200, 225, 255);
        case 10: return rgb(255, 200, 71);
        case 11: return hue(t * 60, .7f, 1);
        case 12: return rgb(255, 222, 140);
    }
    return FG;
}

NSColor *levelColor(int L) {
    int tr = tierOf(L);
    C3 c = tr == 0 ? rgb(116, 116, 116) : tr == 11 ? rgb(230, 170, 255)
        : mix(rgb(200, 200, 200), tierColor(tr, 0), .8f);
    return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:1];
}

/* 0..1 from an integer */
static float scramble(uint32_t h) {
    h = (h ^ (h >> 13)) * 1274126177u;
    return ((h ^ (h >> 16)) & 0xffff) / 65535.f;
}

static float randomAt(int a, int b) {
    return scramble((uint32_t)a * 374761393u + (uint32_t)b * 668265263u + 1013904223u);
}

static float easeOut(float x) { x = clamp01(x); return 1 - (1 - x) * (1 - x) * (1 - x); }
static float easeIn(float x) { x = clamp01(x); return x * x * x; }

static float easeInOut(float x) {
    x = clamp01(x);
    return x < .5f ? 4 * x * x * x : 1 - powf(-2 * x + 2, 3) / 2;
}

static float easeOutBack(float x) {
    x = clamp01(x);
    const float c1 = 1.70158f, c3 = c1 + 1;
    return 1 + c3 * powf(x - 1, 3) + c1 * powf(x - 1, 2);
}

static float bounce(float x) {
    x = clamp01(x);
    const float n = 7.5625f, d = 2.75f;
    if (x < 1 / d) return n * x * x;
    if (x < 2 / d) { x -= 1.5f / d; return n * x * x + .75f; }
    if (x < 2.5 / d) { x -= 2.25f / d; return n * x * x + .9375f; }
    x -= 2.625f / d;
    return n * x * x + .984375f;
}

static CGColorSpaceRef srgb(void) {
    static CGColorSpaceRef s;
    if (!s) s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return s;
}

/* an image drawn the right way up into a flipped context */
static void drawImage(CGContextRef c, CGImageRef im, CGRect r) {
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, r.origin.x, r.origin.y + r.size.height);
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, r.size.width, r.size.height), im);
    CGContextRestoreGState(c);
}

#pragma mark - textures

enum { FLAME5, FLAME6, FIRE, SMOKE, SPARK1, SPARK5, SPARK6, SPARK7, STAR7, STAR8, STAR9, FLARE, LIGHT1, LIGHT3,
    MAGIC1, MAGIC2, MAGIC3, MAGIC4, MAGIC5, TWIRL2, TWIRL3, DOT, BURST, SLASH, NTEX };
static const char *TEXN[NTEX] = { "flame_05", "flame_06", "fire_01", "smoke_05", "spark_01", "spark_05", "spark_06",
    "spark_07", "star_07", "star_08", "star_09", "flare_01", "light_01", "light_03", "magic_01", "magic_02",
    "magic_03", "magic_04", "magic_05", "twirl_02", "twirl_03", "circle_05", "scorch_02", "slash_02" };
static float *gLum[NTEX];
static int gSide[NTEX];
static BOOL gTexOk, gTexTried;

static BOOL loadTextures(void) {
    if (gTexTried) return gTexOk;
    gTexTried = YES;
    for (int i = 0; i < NTEX; i++) {
        NSString *p = [NSBundle.mainBundle pathForResource:@(TEXN[i]) ofType:@"png" inDirectory:@"fx"];
        if (!p) return NO;
        CGDataProviderRef dp = CGDataProviderCreateWithFilename(p.fileSystemRepresentation);
        if (!dp) return NO;
        CGImageRef im = CGImageCreateWithPNGDataProvider(dp, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(dp);
        if (!im) return NO;
        int S = (int)CGImageGetWidth(im), Hh = (int)CGImageGetHeight(im);
        if (S < 4 || Hh != S) { CGImageRelease(im); return NO; }
        uint8_t *px = calloc((size_t)S * S, 4);
        CGContextRef c = CGBitmapContextCreate(px, S, S, 8, S * 4, srgb(),
            (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(c, CGRectMake(0, 0, S, S), im);
        CGContextRelease(c);
        CGImageRelease(im);
        float *l = malloc(sizeof(float) * S * S);
        for (int k = 0; k < S * S; k++) l[k] = px[k * 4] / 255.f;      // red channel = strength
        free(px);
        gLum[i] = l;
        gSide[i] = S;
    }
    gTexOk = YES;
    return YES;
}

#pragma mark - light that adds up

/* As in the Windows app: where light overlaps it goes yellow, then white. glowPut() draws it as premultiplied
   colour with alpha = brightest channel. */
typedef struct {
    CGFloat X0, Y0, sc;
    int W, H, cap;
    float *r, *g, *b;
    uint8_t *px;
    int pcap;
    int mx0, my0, mx1, my1;
} Glow;
static uint8_t TONE[2048];

static void toneInit(void) {
    static BOOL done;
    if (done) return;
    done = YES;
    for (int i = 0; i < 2048; i++) TONE[i] = (uint8_t)lround(255 * (1 - exp(-i / 256.0 * 1.15)));
}

static void glowFree(Glow *G) {
    free(G->r); free(G->g); free(G->b); free(G->px);
    memset(G, 0, sizeof *G);
}

static void glowBegin(Glow *G, CGFloat x0, CGFloat y0, CGFloat w, CGFloat h, CGFloat sc) {
    int W = MAX(4, (int)ceil(w * sc)), H = MAX(4, (int)ceil(h * sc));
    if (W * H > 4000000) { W = MIN(W, 2000); H = MIN(H, 2000); }
    if (G->cap < W * H) {
        free(G->r); free(G->g); free(G->b);
        G->cap = W * H;
        G->r = calloc(G->cap, sizeof(float));
        G->g = calloc(G->cap, sizeof(float));
        G->b = calloc(G->cap, sizeof(float));
    } else {
        memset(G->r, 0, sizeof(float) * W * H);
        memset(G->g, 0, sizeof(float) * W * H);
        memset(G->b, 0, sizeof(float) * W * H);
    }
    G->X0 = x0; G->Y0 = y0; G->sc = sc; G->W = W; G->H = H;
    G->mx0 = W; G->my0 = H; G->mx1 = -1; G->my1 = -1;
}

/* adds texture t, tinted, centred on (cx, cy) in points, size w x h, turned by deg, then flattened by sq */
static void stamp(Glow *G, int t, float cr, float cg, float cb, float a, float cx, float cy, float w, float h,
        float deg, float sq) {
    if (!G->r || a <= .004f || isnan(cx) || isnan(cy) || isnan(w) || isnan(h) || sq <= .01f) return;
    float s = G->sc;
    cx = (cx - G->X0) * s; cy = (cy - G->Y0) * s;
    w *= s; h *= s;
    if (w < .6f || h < .6f) return;
    cr *= a; cg *= a; cb *= a;
    const float *L = gLum[t];
    int S = gSide[t];
    double rad = deg * M_PI / 180;
    float co = cos(rad), si = sin(rad), hw = w / 2, hh = h / 2;
    float ex = fabsf(co) * hw + fabsf(si) * hh, ey = (fabsf(si) * hw + fabsf(co) * hh) * sq;
    int x0 = (int)floorf(cx - ex), x1 = (int)ceilf(cx + ex), y0 = (int)floorf(cy - ey), y1 = (int)ceilf(cy + ey);
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 > G->W - 1) x1 = G->W - 1;
    if (y1 > G->H - 1) y1 = G->H - 1;
    if (x0 > x1 || y0 > y1) return;
    if (x0 < G->mx0) G->mx0 = x0;
    if (y0 < G->my0) G->my0 = y0;
    if (x1 > G->mx1) G->mx1 = x1;
    if (y1 > G->my1) G->my1 = y1;
    float su = S / w, sv = S / h, isq = 1 / sq;
    for (int y = y0; y <= y1; y++) {
        float dy = (y + .5f - cy) * isq;
        int row = y * G->W;
        for (int x = x0; x <= x1; x++) {
            float dx = x + .5f - cx, lx = co * dx + si * dy, ly = -si * dx + co * dy;
            float u = (lx + hw) * su - .5f, v = (ly + hh) * sv - .5f;
            if (u < 0 || v < 0 || u >= S - 1 || v >= S - 1) continue;
            int iu = (int)u, iv = (int)v;
            float fu = u - iu, fv = v - iv;
            int o = iv * S + iu;
            float l = (L[o] * (1 - fu) + L[o + 1] * fu) * (1 - fv) + (L[o + S] * (1 - fu) + L[o + S + 1] * fu) * fv;
            if (l <= 0) continue;
            int p = row + x;
            G->r[p] += cr * l; G->g[p] += cg * l; G->b[p] += cb * l;
        }
    }
}

static float noiseAt(int x, int y) { return scramble((uint32_t)x * 374761393u + (uint32_t)y * 668265263u); }

static float noise(float x, float y) {
    int ix = (int)floorf(x), iy = (int)floorf(y);
    float fx = x - ix, fy = y - iy;
    fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy);
    float a = noiseAt(ix, iy), b = noiseAt(ix + 1, iy), c = noiseAt(ix, iy + 1), d = noiseAt(ix + 1, iy + 1);
    return (a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy;
}

/* a sheet of fire standing on baseY between x0 and x1, cut into tongues by rising noise */
static void flames(Glow *G, float x0, float x1, float baseY, float height, float t, float u, C3 hot, C3 body, C3 tail,
        float strength, float seed) {
    if (!G->r) return;
    float s = G->sc;
    float bx0 = (x0 - G->X0) * s, bx1 = (x1 - G->X0) * s, by = (baseY - G->Y0) * s;
    height *= s; u *= s;
    int ya = MAX(0, (int)(by - height * 1.4f)), yb = MIN(G->H - 1, (int)(by + 9 * u)), xa = MAX(0, (int)bx0),
        xb = MIN(G->W - 1, (int)bx1);
    if (xa > xb || ya > yb || height < 2) return;
    if (xa < G->mx0) G->mx0 = xa;
    if (ya < G->my0) G->my0 = ya;
    if (xb > G->mx1) G->mx1 = xb;
    if (yb > G->my1) G->my1 = yb;
    float sc = .11f / u, rise = t * 34 * u, edge = 9 * u;
    int cols = xb - xa + 1;
    float *hc = malloc(sizeof(float) * cols);
    for (int x = xa; x <= xb; x++) {
        float ex = MIN(x - bx0, bx1 - x) / edge;
        ex = ex <= 0 ? 0 : ex >= 1 ? 1 : ex * ex * (3 - 2 * ex);
        hc[x - xa] = height * ex * (.45f + .9f * noise((x + seed * 37) * sc * .55f, t * .9f + seed));
    }
    for (int y = ya; y <= yb; y++) {
        int row = y * G->W;
        float d = by - y;
        for (int x = xa; x <= xb; x++) {
            float h = hc[x - xa];
            if (h < 1) continue;
            float yn = d / h, nx = (x + seed * 37) * sc, ny = (y + rise) * sc;
            float n = noise(nx, ny) * .6f + noise(nx * 2.4f + 5, ny * 2.4f - t * 1.7f) * .4f;
            n = (n - .5f) * 1.7f + .5f;
            float prof = yn < 0 ? 1 + d / (8 * u) : 1 - yn, v = prof * 1.45f - n * 1.15f;
            if (v <= 0) continue;
            if (v > 1) v = 1;
            C3 c;
            if (v < .3f) { float z = v / .3f; c = (C3){ tail.r * z, tail.g * z, tail.b * z }; }
            else if (v < .6f) c = mix(tail, body, (v - .3f) / .3f);
            else c = mix(body, hot, (v - .6f) / .4f);
            int p = row + x;
            G->r[p] += c.r * strength; G->g[p] += c.g * strength; G->b[p] += c.b * strength;
        }
    }
    free(hc);
}

static void glowPut(Glow *G, CGContextRef ctx) {
    if (!G->r || G->mx1 < G->mx0 || G->my1 < G->my0) return;
    int w = G->mx1 - G->mx0 + 1, h = G->my1 - G->my0 + 1;
    if (G->pcap < w * h * 4) {
        free(G->px);
        G->pcap = w * h * 4;
        G->px = malloc(G->pcap);
    }
    for (int y = 0; y < h; y++) {
        int row = (G->my0 + y) * G->W + G->mx0;
        uint8_t *o = G->px + y * w * 4;
        for (int x = 0; x < w; x++, o += 4) {
            int p = row + x, ir = (int)(G->r[p] * 256), ig = (int)(G->g[p] * 256), ib = (int)(G->b[p] * 256);
            uint8_t br = TONE[ir < 0 ? 0 : ir > 2047 ? 2047 : ir], bg = TONE[ig < 0 ? 0 : ig > 2047 ? 2047 : ig],
                bb = TONE[ib < 0 ? 0 : ib > 2047 ? 2047 : ib];
            uint8_t al = br > bg ? (br > bb ? br : bb) : (bg > bb ? bg : bb);
            o[0] = br; o[1] = bg; o[2] = bb; o[3] = al;
        }
    }
    CGContextRef bc = CGBitmapContextCreate(G->px, w, h, 8, w * 4, srgb(),
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (!bc) return;
    CGImageRef im = CGBitmapContextCreateImage(bc);
    CGContextRelease(bc);
    if (!im) return;
    CGContextSaveGState(ctx);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    drawImage(ctx, im, CGRectMake(G->X0 + G->mx0 / G->sc, G->Y0 + G->my0 / G->sc, w / G->sc, h / G->sc));
    CGContextRestoreGState(ctx);
    CGImageRelease(im);
}

#pragma mark - text

static CTLineRef makeLine(NSString *s, NSFont *f) {
    NSDictionary *a = @{ (id)kCTFontAttributeName: f, (id)kCTForegroundColorFromContextAttributeName: @YES };
    return CTLineCreateWithAttributedString((CFAttributedStringRef)[[NSAttributedString alloc] initWithString:s
        attributes:a]);
}

static CGFloat lineWidth(CTLineRef l) { return CTLineGetTypographicBounds(l, NULL, NULL, NULL); }

/* draws (or, in clip mode, adds to the clip) the line with its baseline at (x, base). No save/restore so a clip
   stays. */
static void drawLine(CGContextRef c, CTLineRef l, CGFloat x, CGFloat base) {
    CGContextTranslateCTM(c, x, base);
    CGContextScaleCTM(c, 1, -1);
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    CGContextSetTextPosition(c, 0, 0);
    CTLineDraw(l, c);
    CGContextScaleCTM(c, 1, -1);
    CGContextTranslateCTM(c, -x, -base);
}

static void fillLine(CGContextRef c, CTLineRef l, CGFloat x, CGFloat base, C3 col, float a) {
    CGColorRef cc = cgColor(col, a);
    CGContextSetFillColorWithColor(c, cc);
    CGColorRelease(cc);
    CGContextSetTextDrawingMode(c, kCGTextFill);
    drawLine(c, l, x, base);
}

/* clip to the outlines of the glyphs (text clip mode does not reach CTLineDraw) */
static void clipToLine(CGContextRef c, CTLineRef l, CGFloat x, CGFloat base) {
    CGMutablePathRef p = CGPathCreateMutable();
    CFArrayRef runs = CTLineGetGlyphRuns(l);
    for (CFIndex r = 0; r < CFArrayGetCount(runs); r++) {
        CTRunRef run = CFArrayGetValueAtIndex(runs, r);
        CTFontRef font = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
        CFIndex n = CTRunGetGlyphCount(run);
        if (!font || n <= 0) continue;
        CGGlyph *gl = malloc(sizeof(CGGlyph) * n);
        CGPoint *ps = malloc(sizeof(CGPoint) * n);
        CTRunGetGlyphs(run, CFRangeMake(0, 0), gl);
        CTRunGetPositions(run, CFRangeMake(0, 0), ps);
        for (CFIndex i = 0; i < n; i++) {
            CGPathRef gp = CTFontCreatePathForGlyph(font, gl[i], NULL);
            if (!gp) continue;
            CGAffineTransform t = CGAffineTransformMake(1, 0, 0, -1, x + ps[i].x, base - ps[i].y);
            CGPathAddPath(p, &t, gp);
            CGPathRelease(gp);
        }
        free(gl); free(ps);
    }
    if (CGPathIsEmpty(p)) CGPathAddRect(p, NULL, CGRectZero);
    CGContextAddPath(c, p);
    CGContextClip(c);
    CGPathRelease(p);
}

static NSString *fitString(NSString *s, NSFont *f, CGFloat w) {
    CTLineRef l = makeLine(s, f);
    CGFloat lw = lineWidth(l);
    CFRelease(l);
    if (lw <= w) return s;
    for (NSInteger n = (NSInteger)s.length - 1; n > 0; n--) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:n];
        if (r.location != (NSUInteger)n) continue;
        NSString *t = [[[s substringToIndex:n] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
            stringByAppendingString:@"…"];
        l = makeLine(t, f);
        lw = lineWidth(l);
        CFRelease(l);
        if (lw <= w) return t;
    }
    return @"…";
}

static void fillGradient(CGContextRef c, CGRect r, C3 a, C3 b) {
    CGColorRef ca = cgColor(a, 1), cb = cgColor(b, 1);
    CFArrayRef arr = (__bridge CFArrayRef)@[(__bridge id)ca, (__bridge id)cb];
    CGGradientRef g = CGGradientCreateWithColors(srgb(), arr, NULL);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)),
        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g);
    CGColorRelease(ca); CGColorRelease(cb);
}

#pragma mark - particles

typedef struct {
    int T, Kind;
    BOOL Front;
    float X, Y, Vx, Vy, Life, Max, W, H, Rot, Vr, A, Grow, Sq, R1, G1, B1, R2, G2, B2, Ang, Va, Rx, Ry, Wob;
    int np;
    CGPoint path[17];
} Pt;
#define MAXPT 320

// level where each movement starts; lasts until the next
static const int MOTION_FROM[] = { 15, 25, 35, 45, 55, 65, 75, 85, 100, 95, 38, 58 };

@implementation NameFx {
    uint32_t rs;
    float seed;
    Pt *pts;
    int npts;
    Glow back, front;
    float acc1, acc2, acc3, acc4, nextBolt, nextWave, nextFountain;
    BOOL started;
    // letter movement
    CGContextRef tlc;
    uint8_t *tlpx;
    int tlcapW, tlcapH;
    CGImageRef tli;
    CGFloat ox, oy, tlw, tlh, tx, tsc;
    int tpw, tph;
    NSString *slotS;
    CGFloat slotSize;
    CGFloat *s0, *s1;
    int ns;
    CGContextRef cur;
    CGFloat sc;
}

+ (NSArray<NSString *> *)motionNames {
    return @[@"wave", @"drop", @"explode", @"shatter", @"ash", @"decode", @"glitch", @"orbit", @"vortex", @"jelly",
        @"melt", @"slice"];
}

+ (int)motionFor:(int)L {
    int best = -1, at = 0;
    for (int i = 0; i < 12; i++)
        if (L >= MOTION_FROM[i] && MOTION_FROM[i] > at) { at = MOTION_FROM[i]; best = i; }
    return best;
}

+ (BOOL)moves:(int)L { return L >= 5; }

- (instancetype)initWithSeed:(uint32_t)s {
    if ((self = [super init])) {
        rs = s ? s : 0x9E3779B9u;
        for (int i = 0; i < 4; i++) [self R];
        seed = [self R] * 100;
        pts = calloc(MAXPT, sizeof(Pt));
        _motion = -1;
        toneInit();
    }
    return self;
}

- (void)dealloc {
    free(pts);
    glowFree(&back); glowFree(&front);
    if (tli) CGImageRelease(tli);
    if (tlc) CGContextRelease(tlc);
    free(tlpx); free(s0); free(s1);
}

- (float)R {
    rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5;
    return (rs & 0xffffff) / 16777216.f;
}

- (float)Rs { return [self R] * 2 - 1; }

- (Pt *)add:(int)tex kind:(int)kind front:(BOOL)fr x:(float)x y:(float)y vx:(float)vx vy:(float)vy max:(float)max
        w:(float)w h:(float)h c1:(C3)c1 c2:(C3)c2 a:(float)a {
    if (npts >= MAXPT) return NULL;
    Pt *p = &pts[npts++];
    memset(p, 0, sizeof *p);
    p->T = tex; p->Kind = kind; p->Front = fr; p->X = x; p->Y = y; p->Vx = vx; p->Vy = vy;
    p->Max = max; p->W = w; p->H = h; p->A = a; p->Grow = 1; p->Sq = 1;
    p->R1 = c1.r; p->G1 = c1.g; p->B1 = c1.b; p->R2 = c2.r; p->G2 = c2.g; p->B2 = c2.b;
    return p;
}

- (CGFloat)draw:(NSString *)name font:(NSFont *)font x:(CGFloat)x y:(CGFloat)y maxW:(CGFloat)maxW level:(int)L
        online:(BOOL)online time:(double)t dt:(double)dt {
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    if (!c) return 0;
    CGContextSaveGState(c);
    CGFloat w = 0;
    @try {
        w = [self run:c name:name font:font x:x y:y maxW:maxW L:L online:online t:t dt:MIN(dt, .1)];
    } @catch (NSException *e) {
        // drawing must never take the program down: plain name
        npts = 0;
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        NSString *s = fitString(name, font, maxW);
        CTLineRef l = makeLine(s, font);
        fillLine(c, l, x, y + font.ascender, online ? FG : MIDC, 1);
        w = lineWidth(l);
        CFRelease(l);
    }
    CGContextRestoreGState(c);
    return w;
}

- (CGFloat)run:(CGContextRef)g name:(NSString *)name font:(NSFont *)f x:(float)x y:(float)y maxW:(float)maxW L:(int)L
        online:(BOOL)online t:(float)t dt:(float)dt {
    cur = g;
    sc = MAX(1, CGContextConvertSizeToDeviceSpace(g, CGSizeMake(1, 1)).width);
    sc = fabs(sc);
    NSString *s = fitString(name, f, maxW);
    CTLineRef line = makeLine(s, f);
    float tw = lineWidth(line), em = f.pointSize, u = em / 15.f;
    float bl = y + f.ascender, top = bl - .74f * em, bot = bl + .04f * em, mid = (top + bot) / 2, H = bot - top,
        cx = x + tw / 2;
    int tier = tierOf(L);
    float k = tierProgress(L);
    C3 c = tierColor(tier, t);
    BOOL live = online && tier >= 2 && loadTextures();
    if (!live) { npts = 0; started = NO; }
    if (live) {
        if (!started) {
            started = YES;
            for (int i = 0; i < 40; i++)
                [self step:tier k:k t:t - (40 - i) * .033f dt:.033f x:x tw:tw top:top bot:bot mid:mid H:H u:u c:c];
        }
        [self step:tier k:k t:t dt:dt x:x tw:tw top:top bot:bot mid:mid H:H u:u c:c];
        if (tier >= 4)
            [self darkBed:g x:x tw:tw top:top bot:bot u:u a:tier == 8 ? .9f : .5f pad:tier == 8 ? 22 * u : 12 * u];
        float bx = floorf(x - 70 * u), by = floorf(top - 46 * u), bw = ceilf(tw + 140 * u), bh = ceilf(H + 72 * u);
        glowBegin(&back, bx, by, bw, bh, sc); glowBegin(&front, bx, by, bw, bh, sc);
        [self backdrop:tier k:k t:t cx:cx mid:mid tw:tw H:H u:u c:c];
        for (int i = 0; i < npts; i++) [self render:&pts[i] t:t];
        glowPut(&back, g);
    }
    BOOL moving = live && online && self.motion >= 0;
    if (moving)
        [self moving:self.motion s:s line:line font:f x:x y:y tw:tw top:top bot:bot mid:mid H:H em:em u:u t:t
            tier:tier k:k online:online c:c];
    else {
        if (live && tier >= 5)
            for (int i = 0; i < 8; i++) {
                double an = i * M_PI / 4;
                fillLine(g, line, x + cos(an) * u, bl + sin(an) * u, (C3){ 0, 0, 0 }, 150 / 255.f);
            }
        [self fill:g line:line tier:tier k:k online:online x:x base:bl top:top bot:bot tw:tw t:t c:c];
        if (!online && tier > 0) fillLine(g, line, x, bl, BG, 110 / 255.f);
    }
    if (live) {
        if (tier >= 3 && !moving) [self sheen:g line:line x:x base:bl tw:tw top:top H:H em:em u:u t:t tier:tier];
        [self foreground:tier k:k t:t cx:cx mid:mid tw:tw H:H u:u c:c];
        glowPut(&front, g);
    }
    CFRelease(line);
    return tw;
}

- (void)fill:(CGContextRef)g line:(CTLineRef)line tier:(int)tier k:(float)k online:(BOOL)online x:(float)x
        base:(float)bl top:(float)top bot:(float)bot tw:(float)tw t:(float)t c:(C3)c {
    if (tier == 0) { fillLine(g, line, x, bl, online ? FG : MIDC, 1); return; }
    fillLine(g, line, x, bl, tier == 11 ? hue(t * 120, .4f, 1) : tier == 1 ? rgb(225, 229, 237) : mix(WHITE, c, .45f),
        1);
    CGContextSaveGState(g);
    clipToLine(g, line, x, bl);
    if (tier == 11) {
        // every colour, running across
        NSMutableArray *cols = [NSMutableArray array];
        CGFloat loc[6];
        for (int i = 0; i < 6; i++) {
            loc[i] = i / 5.0;
            CGColorRef cc = cgColor(hue(t * 120 + i * 60, .4f, 1), 1);
            [cols addObject:(__bridge id)cc];
            CGColorRelease(cc);
        }
        CGGradientRef gr = CGGradientCreateWithColors(srgb(), (__bridge CFArrayRef)cols, loc);
        CGContextDrawLinearGradient(g, gr, CGPointMake(x, 0), CGPointMake(x + MAX(1, tw), 0),
            kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gr);
    } else {
        C3 t0, b0;
        if (tier == 1) {
            t0 = rgb(250, 252, 255);
            b0 = mix(rgb(200, 206, 218), rgb(170, 178, 196), k);
        } else if (tier == 8) { t0 = rgb(240, 230, 255); b0 = rgb(178, 130, 255); }
        else if (tier >= 9) { t0 = WHITE; b0 = mix(WHITE, c, .7f); }
        else { t0 = mix(WHITE, c, .15f); b0 = mix(WHITE, c, .75f); }
        fillGradient(g, CGRectMake(x, top - 1, MAX(1, tw), MAX(1, bot - top + 2)), t0, b0);
    }
    CGContextRestoreGState(g);
}

- (void)sheen:(CGContextRef)g line:(CTLineRef)line x:(float)x base:(float)bl tw:(float)tw top:(float)top H:(float)H
        em:(float)em u:(float)u t:(float)t tier:(int)tier {
    float per = tier >= 10 ? 2.6f : 4.5f, ph = fmodf(t + seed, per);
    if (ph > 1) return;
    float e = ph * ph * (3 - 2 * ph), sx = x - 30 * u + (tw + 60 * u) * e;
    CGRect band = CGRectMake(sx - 18 * u, top - em, 36 * u, H + 2 * em);
    CGContextSaveGState(g);
    CGContextClipToRect(g, band);
    clipToLine(g, line, x, bl);
    CGColorRef a = CGColorCreateSRGB(1, 1, 1, 0), b = CGColorCreateSRGB(1, 1, 1, .55);
    CGGradientRef gr = CGGradientCreateWithColors(srgb(),
        (__bridge CFArrayRef)@[(__bridge id)a, (__bridge id)b, (__bridge id)a], (CGFloat[]){ 0, .5, 1 });
    CGContextDrawLinearGradient(g, gr, CGPointMake(CGRectGetMinX(band), 0), CGPointMake(CGRectGetMaxX(band), 0), 0);
    CGGradientRelease(gr);
    CGColorRelease(a); CGColorRelease(b);
    CGContextRestoreGState(g);
}

/* a dark soft bed under the letters, so they stay readable over the light (from Epic on) */
- (void)darkBed:(CGContextRef)g x:(float)x tw:(float)tw top:(float)top bot:(float)bot u:(float)u a:(float)a
        pad:(float)pad {
    float m = (bot - top) * .2f, rx = (tw + pad) / 2 + pad * .5f, ry = (bot - top + 2 * m) / 2 + pad * .5f;
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, x + tw / 2, (top + bot) / 2);
    CGContextScaleCTM(g, rx, ry);
    CGColorRef c0 = CGColorCreateSRGB(0, 0, 0, a), c1 = CGColorCreateSRGB(0, 0, 0, a * .85),
        c2 = CGColorCreateSRGB(0, 0, 0, 0);
    CGGradientRef gr = CGGradientCreateWithColors(srgb(),
        (__bridge CFArrayRef)@[(__bridge id)c0, (__bridge id)c1, (__bridge id)c2], (CGFloat[]){ 0, .55, 1 });
    CGContextDrawRadialGradient(g, gr, CGPointZero, 0, CGPointZero, 1, 0);
    CGGradientRelease(gr);
    CGColorRelease(c0); CGColorRelease(c1); CGColorRelease(c2);
    CGContextRestoreGState(g);
}

#pragma mark particles: drawing

- (void)render:(Pt *)p t:(float)t {
    float q = p->Life / p->Max;
    if (q < 0 || q >= 1) return;
    Glow *gl = p->Front ? &front : &back;
    float cr = p->R1 + (p->R2 - p->R1) * q, cg = p->G1 + (p->G2 - p->G1) * q, cb = p->B1 + (p->B2 - p->B1) * q,
        scl = 1 + (p->Grow - 1) * q;
    switch (p->Kind) {
        case 0: {
            float e = sinf(M_PI * q);
            stamp(gl, p->T, cr, cg, cb, p->A * e, p->X, p->Y, p->W * scl, p->H * scl, p->Rot, p->Sq);
            break;
        }
        case 1: case 2: {
            float e = MIN(1, q * 8) * (1 - q);
            stamp(gl, p->T, cr, cg, cb, p->A * e, p->X, p->Y, p->W * scl, p->H * scl, p->Rot, p->Sq);
            break;
        }
        case 3:
            for (int i = 0; i < 9; i++) {
                float a = p->Ang - i * .07f * (p->Va > 0 ? 1 : p->Va < 0 ? -1 : 0), e = (1 - i / 9.f);
                e *= e;
                float px = p->X + cosf(a) * p->Rx, py = p->Y + sinf(a) * p->Ry;
                Glow *gg = sinf(a) > 0 ? &front : &back;
                float s = p->W * (1 - i * .07f);
                stamp(gg, DOT, cr, cg, cb, p->A * e * MIN(1, q * 5) * MIN(1, (1 - q) * 5), px, py, s, s, 0, 1);
                if (i == 0)
                    stamp(gg, STAR7, 1, 1, 1, p->A * .8f * MIN(1, (1 - q) * 5), px, py, s * 3, s * 3, p->Ang * 60, 1);
            }
            break;
        case 4: {
            float rr = (1 - q) * (1 - q), a = p->Ang + q * p->Va, px = p->X + cosf(a) * p->Rx * rr,
                py = p->Y + sinf(a) * p->Ry * rr, e = MIN(1, q * 4) * (1 - q * q);
            stamp(gl, p->T, cr, cg, cb, p->A * e, px, py, p->W * (.4f + .6f * rr), p->H * (.4f + .6f * rr), a * 57.3f,
                1);
            break;
        }
        case 5: {
            float e = MIN(1, q * 8) * (1 - q), s = 1 - .55f * q;
            if (q > .4f) {
                float z = (q - .4f) / .6f;
                cr = p->R2 * (1 - z * .45f); cg = p->G2 * (1 - z * .8f); cb = p->B2 * (1 - z * .9f);
            } else {
                float z = q / .4f;
                cr = p->R1 + (p->R2 - p->R1) * z; cg = p->G1 + (p->G2 - p->G1) * z;
                cb = p->B1 + (p->B2 - p->B1) * z;
            }
            float wx = sinf(t * 9 + p->Wob) * p->W * .3f * q;
            stamp(gl, p->T, cr, cg, cb, p->A * e, p->X + wx, p->Y, p->W * s, p->H * s, p->Rot + wx * 2, 1);
            break;
        }
        case 6: {
            float e = (1 - q) * (1 - q), s = .2f + 1.4f * sqrtf(q);
            stamp(gl, p->T, cr, cg, cb, p->A * e, p->X, p->Y, p->W * s, p->H * s, p->Rot, p->Sq);
            break;
        }
        case 7: {
            if (p->np < 2) break;
            float fl = (q < .15f ? 1 : ([self R] < .7f ? 1 : .35f)) * (1 - q * q);
            for (int i = 0; i + 1 < p->np; i++) {
                CGPoint a0 = p->path[i], a1 = p->path[i + 1];
                float dx = a1.x - a0.x, dy = a1.y - a0.y, len = sqrtf(dx * dx + dy * dy);
                int n = MAX(1, (int)(len / 1.3f));
                for (int j = 0; j < n; j++) {
                    float sx = a0.x + dx * j / n, sy = a0.y + dy * j / n;
                    if ((j & 3) == 0) stamp(gl, DOT, cr, cg, cb, .16f * p->A * fl, sx, sy, p->W * 9, p->W * 9, 0, 1);
                    stamp(gl, DOT, cr, cg, cb, .4f * p->A * fl, sx, sy, p->W * 3.5f, p->W * 3.5f, 0, 1);
                    stamp(gl, DOT, 1, 1, 1, p->A * fl, sx, sy, p->W * 1.4f, p->W * 1.4f, 0, 1);
                }
            }
            break;
        }
    }
}

#pragma mark particles: birth and movement

- (void)step:(int)tier k:(float)k t:(float)t dt:(float)dt x:(float)x tw:(float)tw top:(float)top bot:(float)bot
        mid:(float)mid H:(float)H u:(float)u c:(C3)c {
    [self spawn:tier k:k t:t dt:dt x:x tw:tw top:top bot:bot mid:mid H:H u:u c:c];
    for (int i = npts - 1; i >= 0; i--) {
        Pt *p = &pts[i];
        p->Life += dt;
        if (p->Life >= p->Max) { pts[i] = pts[--npts]; continue; }
        p->X += p->Vx * dt; p->Y += p->Vy * dt; p->Rot += p->Vr * dt;
        if (p->Kind == 3) p->Ang += p->Va * dt;
        if (p->Kind == 2) {
            float dmp = powf(.25f, dt);
            p->Vx *= dmp;
            p->Vy = p->Vy * dmp + 70 * u * dt;
        }
    }
}

- (void)fire:(float)rate dt:(float)dt x:(float)x tw:(float)tw top:(float)top bot:(float)bot u:(float)u
        size:(float)size rise:(float)rise hot:(C3)hot body:(C3)body tail:(C3)tail a:(float)a acc:(float *)acc {
    *acc += rate * dt;
    while (*acc > 1) {
        (*acc)--;
        float px = x + (.02f + .96f * [self R]) * tw, py = bot - (bot - top) * (.1f + .7f * [self R]),
            w = size * (.7f + .6f * [self R]) * u;
        BOOL wisp = [self R] < .45f;
        int tex = wisp ? ([self R] < .5f ? FLAME5 : FLAME6) : DOT;
        float vx = [self Rs] * 5 * u, vy = -rise * (.7f + .6f * [self R]) * u, mx = .5f + .35f * [self R];
        C3 end = [self R] < .5f ? body : tail;
        Pt *p = [self add:tex kind:5 front:NO x:px y:py vx:vx vy:vy max:mx w:wisp ? w * 1.1f : w
            h:wisp ? w * 2.6f : w * 1.5f c1:hot c2:end a:a];
        if (p) { p->Wob = [self R] * 6.28f; p->Rot = wisp ? [self Rs] * 10 : 0; }
    }
}

- (void)embers:(float)rate dt:(float)dt x:(float)x tw:(float)tw top:(float)top u:(float)u c:(C3)c acc:(float *)acc {
    *acc += rate * dt;
    while (*acc > 1) {
        (*acc)--;
        float s = (1.6f + 1.4f * [self R]) * u, px = x + [self R] * tw, py = top + [self R] * 5 * u,
            vx = [self Rs] * 10 * u, vy = -(20 + 26 * [self R]) * u, mx = .7f + .8f * [self R];
        [self add:DOT kind:1 front:YES x:px y:py vx:vx vy:vy max:mx w:s h:s c1:WHITE c2:c a:1];
    }
}

- (void)twinkle:(float)rate dt:(float)dt x0:(float)x0 x1:(float)x1 y0:(float)y0 y1:(float)y1 u:(float)u tex:(int)tex
        size:(float)size c:(C3)c a:(float)a acc:(float *)acc {
    *acc += rate * dt;
    while (*acc > 1) {
        (*acc)--;
        float s = size * (.6f + .7f * [self R]) * u, px = x0 + [self R] * (x1 - x0), py = y0 + [self R] * (y1 - y0),
            mx = .35f + .4f * [self R];
        Pt *p = [self add:tex kind:0 front:YES x:px y:py vx:0 vy:0 max:mx w:s h:s c1:c c2:c a:a];
        if (p) { p->Rot = [self R] * 90; p->Vr = [self Rs] * 60; }
    }
}

- (void)comets:(int)want x:(float)x tw:(float)tw mid:(float)mid u:(float)u rx:(float)rx ry:(float)ry
        speed:(float)speed c:(C3)c size:(float)size rainbow:(BOOL)rainbow {
    int have = 0;
    for (int i = 0; i < npts; i++)
        if (pts[i].Kind == 3) have++;
    while (have < want) {
        have++;
        C3 cc = rainbow ? hue([self R] * 360, .6f, 1) : c;
        float mx = 2.5f + 2 * [self R];
        Pt *p = [self add:DOT kind:3 front:NO x:x + tw / 2 y:mid vx:0 vy:0 max:mx w:size * u h:size * u c1:cc c2:cc
            a:1];
        if (!p) break;
        p->Rx = rx * (.92f + .16f * [self R]);
        p->Ry = ry * (.85f + .3f * [self R]);
        p->Ang = [self R] * 6.28f;
        p->Va = speed * (.8f + .4f * [self R]);
    }
}

- (void)boltX0:(float)x0 y0:(float)y0 x1:(float)x1 y1:(float)y1 u:(float)u c:(C3)c width:(float)width life:(float)life
        a:(float)a {
    CGPoint pl[17], nx[17];
    int n = 2;
    pl[0] = CGPointMake(x0, y0);
    pl[1] = CGPointMake(x1, y1);
    float dev = sqrtf((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0)) * .22f;
    for (int lv = 0; lv < 4; lv++) {
        int m = 0;
        for (int i = 0; i + 1 < n; i++) {
            CGPoint a0 = pl[i], a1 = pl[i + 1];
            nx[m++] = a0;
            float dx = a1.x - a0.x, dy = a1.y - a0.y, len = sqrtf(dx * dx + dy * dy) + .001f, o = [self Rs] * dev;
            nx[m++] = CGPointMake((a0.x + a1.x) / 2 - dy / len * o, (a0.y + a1.y) / 2 + dx / len * o);
        }
        nx[m++] = pl[n - 1];
        memcpy(pl, nx, sizeof(CGPoint) * m);
        n = m;
        dev *= .5f;
    }
    Pt *p = [self add:DOT kind:7 front:YES x:0 y:0 vx:0 vy:0 max:life w:width * u h:width * u c1:c c2:c a:a];
    if (p) { p->np = n; memcpy(p->path, pl, sizeof(CGPoint) * n); }
}

- (void)storm:(float)t k:(float)k x:(float)x tw:(float)tw top:(float)top bot:(float)bot mid:(float)mid u:(float)u
        c:(C3)c every:(float)every rainbow:(BOOL)rainbow {
    if (t < nextBolt) return;
    nextBolt = t + every * (.4f + [self R]);
    C3 cc = rainbow ? hue([self R] * 360, .7f, 1) : c;
    int kind = (int)([self R] * 3) % 3;
    if (kind == 0) {
        float ya = mid + [self Rs] * 6 * u, yb = mid + [self Rs] * 6 * u, lf = .24f + .1f * [self R];
        [self boltX0:x - 30 * u y0:ya x1:x + tw + 30 * u y1:yb u:u c:cc width:1.4f + .5f * k life:lf a:1.2f];
    } else if (kind == 1) {
        float a = x + [self R] * tw, ax = a + [self Rs] * 20 * u;
        [self boltX0:ax y0:top - 36 * u x1:a y1:mid u:u c:cc width:1.2f + .4f * k life:.2f a:1];
    } else {
        float a = x + [self R] * tw;
        [self boltX0:x - 20 * u y0:top - 10 * u x1:a y1:mid u:u c:cc width:1 life:.18f a:.9f];
        [self boltX0:a y0:mid x1:x + tw + 24 * u y1:bot + 12 * u u:u c:cc width:1 life:.18f a:.9f];
    }
    float fx = x + [self R] * tw;
    Pt *f = [self add:SPARK1 kind:0 front:YES x:fx y:mid vx:0 vy:0 max:.18f w:(22 + 12 * k) * u h:(22 + 12 * k) * u
        c1:cc c2:cc a:.9f];
    if (f) f->Rot = [self R] * 360;
    for (int i = 0; i < 5 + (int)(6 * k); i++) {
        float a = [self R] * 6.283f, sp = (40 + 50 * [self R]) * u, s = 1.6f * u, mx = .25f + .25f * [self R];
        [self add:DOT kind:2 front:YES x:fx y:mid vx:cosf(a) * sp vy:sinf(a) * sp * .7f max:mx w:s h:s c1:WHITE c2:cc
            a:1];
    }
}

- (void)voidRate:(float)rate dt:(float)dt x:(float)x tw:(float)tw mid:(float)mid u:(float)u c:(C3)c
        rainbow:(BOOL)rainbow acc:(float *)acc {
    *acc += rate * dt;
    while (*acc > 1) {
        (*acc)--;
        C3 cc = rainbow ? hue([self R] * 360, .7f, 1) : mix(c, WHITE, [self R] * .4f);
        BOOL streak = [self R] < .5f, fr = [self R] < .4f;
        float mx = .9f + .6f * [self R];
        Pt *p = [self add:streak ? SPARK7 : DOT kind:4 front:fr x:x + tw / 2 y:mid vx:0 vy:0 max:mx
            w:streak ? 18 * u : 4.5f * u h:streak ? 5 * u : 4.5f * u c1:cc c2:mix(cc, WHITE, .6f)
            a:streak ? 1.2f : 1.4f];
        if (p) {
            p->Rx = tw / 2 + (24 + 14 * [self R]) * u;
            p->Ry = (14 + 8 * [self R]) * u;
            p->Ang = [self R] * 6.28f;
            p->Va = 2.6f + [self R];
        }
    }
}

- (void)fountain:(float)t x:(float)x tw:(float)tw mid:(float)mid u:(float)u c:(C3)c n:(int)n every:(float)every
        rainbow:(BOOL)rainbow {
    if (t < nextFountain) return;
    nextFountain = t + every;
    for (int i = 0; i < n; i++) {
        float a = M_PI * (1.1f + .8f * [self R]), sp = (50 + 60 * [self R]) * u, s = (1.5f + [self R]) * u;
        C3 cc = rainbow ? hue([self R] * 360, .6f, 1) : c;
        float px = x + tw / 2 + [self Rs] * tw / 3, mx = .6f + .4f * [self R];
        [self add:DOT kind:2 front:YES x:px y:mid vx:cosf(a) * sp vy:sinf(a) * sp max:mx w:s h:s c1:WHITE c2:cc a:1];
    }
}

- (void)pillars:(float)rate dt:(float)dt x:(float)x tw:(float)tw bot:(float)bot u:(float)u c:(C3)c acc:(float *)acc {
    *acc += rate * dt;
    while (*acc > 1) {
        (*acc)--;
        float px = x + [self R] * tw, vy = -(60 + 40 * [self R]) * u, mx = .55f + .3f * [self R];
        [self add:DOT kind:1 front:NO x:px y:bot - 4 * u vx:0 vy:vy max:mx w:2.6f * u h:26 * u c1:mix(c, WHITE, .5f)
            c2:c a:.55f];
    }
}

- (void)spawn:(int)tier k:(float)k t:(float)t dt:(float)dt x:(float)x tw:(float)tw top:(float)top bot:(float)bot
        mid:(float)mid H:(float)H u:(float)u c:(C3)c {
    switch (tier) {
        case 2: [self embers:1 + 2 * k dt:dt x:x tw:tw top:top + H * .5f u:u c:c acc:&acc1]; break;
        case 3:
            [self twinkle:2.5f + 4 * k dt:dt x0:x x1:x + tw y0:top y1:bot u:u tex:STAR7 size:11 + 6 * k
                c:mix(c, WHITE, .4f) a:1 acc:&acc1];
            [self embers:1 + 2 * k dt:dt x:x tw:tw top:top + H * .5f u:u c:c acc:&acc2];
            break;
        case 4:
            [self comets:1 + (int)(2 * k) x:x tw:tw mid:mid u:u rx:tw / 2 + 12 * u ry:9 * u speed:2.6f
                c:mix(c, WHITE, .2f) size:3.2f rainbow:NO];
            acc2 += (5 + 7 * k) * dt;
            while (acc2 > 1) {
                acc2--;
                float s = (7 + 5 * k) * u, px = x + [self R] * tw, py = mid + [self Rs] * H / 2,
                    vx = [self Rs] * 5 * u, vy = -(16 + 14 * [self R]) * u, mx = .8f + .5f * [self R];
                Pt *p = [self add:MAGIC5 kind:1 front:YES x:px y:py vx:vx vy:vy max:mx w:s h:s c1:mix(c, WHITE, .5f)
                    c2:c a:.9f];
                if (p) p->Vr = [self Rs] * 120;
            }
            [self twinkle:1 + 2 * k dt:dt x0:x x1:x + tw y0:top y1:bot u:u tex:STAR7 size:10 c:mix(c, WHITE, .5f) a:1
                acc:&acc3];
            break;
        case 5:
            [self fire:18 + 16 * k dt:dt x:x tw:tw top:top bot:bot u:u size:9 + 4 * k rise:40 + 16 * k
                hot:rgb(255, 240, 190) body:rgb(255, 120, 20) tail:rgb(255, 70, 0) a:1.1f acc:&acc1];
            [self embers:8 + 10 * k dt:dt x:x tw:tw top:top u:u c:rgb(255, 150, 40) acc:&acc2];
            break;
        case 6:
            [self fire:24 + 18 * k dt:dt x:x tw:tw top:top bot:bot u:u size:11 + 4 * k rise:50 + 18 * k
                hot:rgb(255, 220, 200) body:rgb(255, 40, 50) tail:rgb(220, 0, 40) a:1.15f acc:&acc1];
            [self embers:14 + 12 * k dt:dt x:x tw:tw top:top u:u c:rgb(255, 60, 60) acc:&acc2];
            [self twinkle:1 + 2 * k dt:dt x0:x x1:x + tw y0:top - 6 * u y1:top + 4 * u u:u tex:SPARK1 size:14
                c:rgb(255, 80, 60) a:.5f acc:&acc3];
            break;
        case 7:
            [self storm:t k:k x:x tw:tw top:top bot:bot mid:mid u:u c:c every:.22f - .1f * k rainbow:NO];
            [self twinkle:4 + 5 * k dt:dt x0:x - 6 * u x1:x + tw + 6 * u y0:top - 2 * u y1:bot + 2 * u u:u tex:SPARK7
                size:12 c:mix(c, WHITE, .3f) a:.8f acc:&acc1];
            break;
        case 8:
            [self voidRate:60 + 50 * k dt:dt x:x tw:tw mid:mid u:u c:c rainbow:NO acc:&acc1];
            [self twinkle:1 + 2 * k dt:dt x0:x x1:x + tw y0:top y1:bot u:u tex:MAGIC4 size:12 c:rgb(210, 170, 255)
                a:.8f acc:&acc2];
            break;
        case 9:
            [self twinkle:16 + 14 * k dt:dt x0:x - 50 * u x1:x + tw + 50 * u y0:top - 26 * u y1:bot + 18 * u u:u
                tex:STAR8 size:12 + 7 * k c:mix(c, WHITE, .5f) a:1.4f acc:&acc1];
            [self twinkle:5 + 4 * k dt:dt x0:x x1:x + tw y0:top y1:bot u:u tex:STAR7 size:18 c:WHITE a:1.3f
                acc:&acc2];
            [self comets:1 + (int)(2 * k) x:x tw:tw mid:mid u:u rx:tw / 2 + 26 * u ry:13 * u speed:1.6f
                c:rgb(200, 230, 255) size:2.6f rainbow:NO];
            break;
        case 10:
            [self fire:20 + 16 * k dt:dt x:x tw:tw top:top bot:bot u:u size:10 + 4 * k rise:46 + 16 * k
                hot:rgb(255, 252, 230) body:rgb(255, 180, 40) tail:rgb(255, 120, 0) a:1.1f acc:&acc1];
            [self pillars:5 + 6 * k dt:dt x:x tw:tw bot:bot u:u c:rgb(255, 220, 120) acc:&acc2];
            [self fountain:t x:x tw:tw mid:mid u:u c:rgb(255, 200, 80) n:10 + (int)(10 * k) every:1.4f rainbow:NO];
            [self comets:2 + (int)(2 * k) x:x tw:tw mid:mid u:u rx:tw / 2 + 18 * u ry:11 * u speed:3
                c:rgb(255, 220, 140) size:3.2f rainbow:NO];
            [self twinkle:2 + 2 * k dt:dt x0:x - 10 * u x1:x + tw + 10 * u y0:top - 10 * u y1:bot u:u tex:MAGIC3
                size:16 c:rgb(255, 240, 200) a:.8f acc:&acc3];
            break;
        case 11:
            [self fire:20 + 14 * k dt:dt x:x tw:tw top:top bot:bot u:u size:10 + 4 * k rise:50 hot:hue(t * 90, .2f, 1)
                body:hue(t * 90 + 60, .9f, 1) tail:hue(t * 90 + 160, .9f, 1) a:1.1f acc:&acc1];
            [self storm:t k:k x:x tw:tw top:top bot:bot mid:mid u:u c:c every:.3f - .1f * k rainbow:YES];
            [self voidRate:20 + 20 * k dt:dt x:x tw:tw mid:mid u:u c:c rainbow:YES acc:&acc2];
            [self comets:3 x:x tw:tw mid:mid u:u rx:tw / 2 + 22 * u ry:12 * u speed:3.2f c:c size:3.4f rainbow:YES];
            [self twinkle:5 dt:dt x0:x - 40 * u x1:x + tw + 40 * u y0:top - 24 * u y1:bot + 16 * u u:u tex:STAR8
                size:12 c:hue(t * 90 + 240, .4f, 1) a:1 acc:&acc3];
            break;
        case 12:
            [self fire:36 dt:dt x:x tw:tw top:top bot:bot u:u size:14 rise:66 hot:rgb(255, 255, 240)
                body:rgb(255, 180, 40) tail:rgb(255, 100, 0) a:1.2f acc:&acc1];
            [self pillars:12 dt:dt x:x - 10 * u tw:tw + 20 * u bot:bot u:u c:rgb(255, 230, 150) acc:&acc2];
            [self storm:t k:1 x:x tw:tw top:top bot:bot mid:mid u:u c:rgb(255, 225, 150) every:.4f rainbow:NO];
            [self voidRate:24 dt:dt x:x tw:tw mid:mid u:u c:rgb(255, 210, 120) rainbow:NO acc:&acc4];
            [self fountain:t x:x tw:tw mid:mid u:u c:rgb(255, 210, 90) n:26 every:1.1f rainbow:NO];
            [self comets:4 x:x tw:tw mid:mid u:u rx:tw / 2 + 24 * u ry:13 * u speed:3.6f c:rgb(255, 235, 170)
                size:3.6f rainbow:NO];
            [self twinkle:8 dt:dt x0:x - 50 * u x1:x + tw + 50 * u y0:top - 28 * u y1:bot + 18 * u u:u tex:STAR8
                size:14 c:WHITE a:1 acc:&acc3];
            if (t >= nextWave) {
                nextWave = t + 1.6f;
                Pt *w = [self add:LIGHT3 kind:6 front:NO x:x + tw / 2 y:(top + bot) / 2 vx:0 vy:0 max:.9f
                    w:tw + 90 * u h:tw + 90 * u c1:rgb(255, 240, 190) c2:rgb(255, 160, 40) a:.9f];
                if (w) w->Sq = .3f;
                Pt *fl = [self add:STAR9 kind:0 front:YES x:x + tw / 2 y:(top + bot) / 2 vx:0 vy:0 max:.35f w:60 * u
                    h:60 * u c1:WHITE c2:WHITE a:1];
                if (fl) fl->Rot = [self R] * 90;
            }
            break;
    }
}

/* things behind the name that do not travel: auras, rings, rays */
- (void)backdrop:(int)tier k:(float)k t:(float)t cx:(float)cx mid:(float)mid tw:(float)tw H:(float)H u:(float)u
        c:(C3)c {
    float pulse = .8f + .2f * sinf(t * 2.4f + seed), cr = c.r, cg = c.g, cb = c.b;
    float fx0 = cx - tw / 2 - 3 * u, fx1 = cx + tw / 2 + 3 * u, fb = mid + H * .1f;
    switch (tier) {
        case 5:
            flames(&back, fx0, fx1, fb, H * (2.4f + 1.2f * k), t, u, rgb(255, 240, 190), rgb(255, 130, 20),
                rgb(170, 30, 0), 1.1f, seed);
            break;
        case 6:
            flames(&back, fx0 - 4 * u, fx1 + 4 * u, fb, H * (3 + 1.2f * k), t * 1.2f, u, rgb(255, 210, 190),
                rgb(255, 40, 60), rgb(110, 0, 30), 1.2f, seed);
            break;
        case 10:
            flames(&back, fx0, fx1, fb, H * (2.8f + 1.2f * k), t, u, rgb(255, 255, 235), rgb(255, 190, 50),
                rgb(180, 80, 0), 1.1f, seed);
            break;
        case 11:
            flames(&back, fx0, fx1, fb, H * (3 + 1 * k), t, u, hue(t * 90, .15f, 1), hue(t * 90 + 60, .9f, 1),
                hue(t * 90 + 160, .9f, .6f), 1.1f, seed);
            break;
        case 12:
            flames(&back, fx0 - 6 * u, fx1 + 6 * u, fb, H * 4.2f, t * 1.3f, u, rgb(255, 255, 245), rgb(255, 200, 60),
                rgb(200, 70, 0), 1.25f, seed);
            break;
    }
    Glow *b = &back;
    switch (tier) {
        case 2: stamp(b, LIGHT1, cr, cg, cb, (.22f + .2f * k) * pulse, cx, mid, tw + 30 * u, 3.2f * H, 0, 1); break;
        case 3: stamp(b, LIGHT1, cr, cg, cb, (.35f + .25f * k) * pulse, cx, mid, tw + 40 * u, 3.6f * H, 0, 1); break;
        case 4:
            stamp(b, LIGHT1, cr, cg, cb, (.55f + .3f * k) * pulse, cx, mid, tw + 50 * u, 4 * H, 0, 1);
            stamp(b, TWIRL3, cr, cg, cb, .35f + .3f * k, cx, mid, tw + 40 * u, tw + 40 * u, t * 100, .28f);
            break;
        case 5:
            stamp(b, LIGHT1, 1, .45f, .1f, (.5f + .3f * k) * pulse, cx, mid - 3 * u, tw + 44 * u, 4 * H, 0, 1);
            break;
        case 6:
            stamp(b, LIGHT1, 1, .15f, .2f, (.6f + .3f * k) * pulse, cx, mid - 3 * u, tw + 54 * u, 4.6f * H, 0, 1);
            stamp(b, BURST, 1, .25f, .2f, (.25f + .2f * k) * pulse, cx, mid, tw + 50 * u, tw + 50 * u, t * 15, .45f);
            break;
        case 7: {
            float fl = .55f + .45f * fabsf(sinf(t * 13 + seed) * sinf(t * 5.3f));
            stamp(b, LIGHT1, cr, cg, cb, (.65f + .35f * k) * fl, cx, mid, tw + 56 * u, 4.4f * H, 0, 1);
            stamp(b, SPARK1, cr, cg, cb, .35f * fl, cx, mid, tw + 40 * u, 3 * H, t * 200, 1);
            break;
        }
        case 8:
            stamp(b, LIGHT3, cr, cg, cb, .25f + .1f * k, cx, mid, tw + 74 * u, tw + 74 * u, 0, .3f);
            stamp(b, TWIRL3, cr, cg, cb, .45f + .25f * k, cx, mid, tw + 66 * u, tw + 66 * u, t * 160, .3f);
            stamp(b, TWIRL2, .7f, .4f, 1, .55f, cx, mid, tw + 46 * u, tw + 46 * u, t * 220 + 90, .3f);
            break;
        case 9:
            stamp(b, LIGHT1, cr, cg, cb, (.7f + .3f * k) * pulse, cx, mid, tw + 70 * u, 4.6f * H, 0, 1);
            stamp(b, STAR9, 1, 1, 1, (.6f + .3f * k) * pulse, cx, mid, 7 * H, 7 * H, t * 12, 1);
            stamp(b, BURST, .7f, .85f, 1, .6f + .3f * k, cx, mid, tw + 96 * u, tw + 96 * u, -t * 10, .45f);
            stamp(b, MAGIC3, .8f, .9f, 1, (.5f + .3f * k) * pulse, cx, mid, 8 * H, 8 * H, t * 20, .4f);
            break;
        case 10:
            stamp(b, LIGHT1, 1, .7f, .2f, (.6f + .3f * k) * pulse, cx, mid, tw + 60 * u, 4.6f * H, 0, 1);
            stamp(b, BURST, 1, .8f, .4f, (.5f + .3f * k) * pulse, cx, mid, tw + 90 * u, tw + 90 * u, t * 20, .5f);
            break;
        case 11: {
            C3 a = hue(t * 60 + 180, .8f, 1), b2 = hue(t * 60 + 60, .8f, 1);
            stamp(b, LIGHT1, a.r, a.g, a.b, .7f * pulse, cx, mid, tw + 60 * u, 4.6f * H, 0, 1);
            stamp(b, TWIRL3, b2.r, b2.g, b2.b, .8f, cx, mid, tw + 66 * u, tw + 66 * u, t * 170, .3f);
            stamp(b, BURST, cr, cg, cb, .5f * pulse, cx, mid, tw + 90 * u, tw + 90 * u, -t * 25, .5f);
            break;
        }
        case 12:
            stamp(b, LIGHT1, 1, .75f, .3f, .9f * pulse, cx, mid, tw + 70 * u, 5 * H, 0, 1);
            stamp(b, MAGIC1, 1, .78f, .4f, .9f, cx, mid, tw + 96 * u, tw + 96 * u, t * 30, .3f);
            stamp(b, MAGIC2, 1, .9f, .7f, .7f, cx, mid, tw + 56 * u, tw + 56 * u, -t * 55, .3f);
            stamp(b, BURST, 1, .85f, .5f, .7f * pulse, cx, mid, tw + 110 * u, tw + 110 * u, t * 18, .5f);
            break;
    }
}

/* light in front of the name that does not travel: lens streaks, blades going round */
- (void)foreground:(int)tier k:(float)k t:(float)t cx:(float)cx mid:(float)mid tw:(float)tw H:(float)H u:(float)u
        c:(C3)c {
    if (tier == 9 || tier == 12 || tier == 11) {
        float a = (tier == 9 ? .8f + .2f * k : .8f) * (.75f + .25f * sinf(t * 3 + seed));
        C3 fc = tier == 11 ? hue(t * 60, .4f, 1) : tier == 12 ? rgb(255, 235, 190) : rgb(210, 235, 255);
        stamp(&front, FLARE, fc.r, fc.g, fc.b, a, cx, mid, tw * 2.2f + 60 * u, 14 * u, 0, 1);
    }
    if (tier == 10 || tier == 12) {
        float sz = tw + 44 * u;
        stamp(&front, SLASH, 1, .9f, .6f, .55f, cx, mid, sz, sz, t * 280, .38f);
        stamp(&front, SLASH, 1, .9f, .6f, .4f, cx, mid, sz * .86f, sz * .86f, t * 280 + 180, .38f);
    }
}

#pragma mark - letters that move (Motion.cs)

/* each letter's left and right edge from the start of the name; a composed character (emoji, pair) moves as one */
- (void)slots:(NSString *)s line:(CTLineRef)line size:(CGFloat)fs {
    if ([s isEqualToString:slotS] && fs == slotSize) return;
    slotS = [s copy];
    slotSize = fs;
    int n = (int)s.length;
    free(s0); free(s1);
    s0 = calloc(MAX(1, n), sizeof(CGFloat));
    s1 = calloc(MAX(1, n), sizeof(CGFloat));
    ns = n;
    for (int i = 0; i < n;) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:i];
        CGFloat a = CTLineGetOffsetForStringIndex(line, r.location, NULL),
            b = CTLineGetOffsetForStringIndex(line, NSMaxRange(r), NULL);
        if (b < a) {
            CGFloat z = a;
            a = b; b = z;
        }
        s0[i] = a;
        s1[i] = b;
        for (NSUInteger j = r.location + 1; j < NSMaxRange(r) && j < (NSUInteger)n; j++) {
            s0[j] = a;
            s1[j] = a;
        }      // the rest of the sequence: no width, skipped
        i = (int)NSMaxRange(r);
    }
}

/* the name, coloured as usual, into a picture */
- (void)layer:(CTLineRef)line x:(float)x y:(float)y base:(float)bl tw:(float)tw em:(float)em u:(float)u tier:(int)tier
        k:(float)k online:(BOOL)online top:(float)top bot:(float)bot H:(float)H t:(float)t c:(C3)c {
    CGFloat pad = ceil(4 * u) + 2;
    ox = floor(x) - pad;
    oy = floor(y) - pad;
    tx = x;
    tlw = ceil(tw) + 2 * pad + 2;
    tlh = ceil(em * 1.4) + 2 * pad;
    int pw = (int)ceil(tlw * sc), ph = (int)ceil(tlh * sc);
    if (!tlc || pw > tlcapW || ph > tlcapH || fabs(tsc - sc) > .01) {
        if (tlc) CGContextRelease(tlc);
        free(tlpx);
        tlcapW = pw + 32; tlcapH = ph + 8;
        tlpx = calloc((size_t)tlcapW * tlcapH, 4);
        tlc = CGBitmapContextCreate(tlpx, tlcapW, tlcapH, 8, tlcapW * 4, srgb(),
            (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    }
    tsc = sc; tpw = pw; tph = ph;
    memset(tlpx, 0, (size_t)tlcapW * tlcapH * 4);
    CGContextRef lg = tlc;
    CGContextSaveGState(lg);
    // memory row 0 = top; points with y down, origin at (ox, oy)
    CGContextTranslateCTM(lg, 0, tlcapH);
    CGContextScaleCTM(lg, sc, -sc);
    CGContextTranslateCTM(lg, -ox, -oy);
    if (tier >= 5)
        for (int i = 0; i < 8; i++) {
            double an = i * M_PI / 4;
            fillLine(lg, line, x + cos(an) * u, bl + sin(an) * u, (C3){ 0, 0, 0 }, 150 / 255.f);
        }
    [self fill:lg line:line tier:tier k:k online:online x:x base:bl top:top bot:bot tw:tw t:t c:c];
    if (!online) fillLine(lg, line, x, bl, BG, 110 / 255.f);
    if (tier >= 3) [self sheen:lg line:line x:x base:bl tw:tw top:top H:H em:em u:u t:t tier:tier];
    CGContextRestoreGState(lg);
    if (tli) CGImageRelease(tli);
    CGImageRef all = CGBitmapContextCreateImage(tlc);
    tli = all ? CGImageCreateWithImageInRect(all, CGRectMake(0, 0, pw, ph)) : NULL;
    if (all) CGImageRelease(all);
}

- (CGRect)tlRect { return CGRectMake(ox, oy, tpw / sc, tph / sc); }

- (void)whole {
    if (tli) drawImage(cur, tli, [self tlRect]);
}

/* letter i, moved by (dx, dy), turned, scaled round (its middle, py), with opacity a */
- (void)letter:(int)i u:(float)u dx:(float)dx dy:(float)dy rot:(float)rot sx:(float)sx sy:(float)sy a:(float)a
        py:(float)py {
    if (i >= ns || !tli) return;
    CGFloat l = s0[i], r = s1[i];
    if (r - l < .5 || a <= .01f) return;
    CGFloat x0 = MAX(ox, tx + l - u), x1 = MIN(ox + tlw, tx + r + u);
    if (x1 <= x0) return;
    CGFloat cx = (x0 + x1) / 2;
    CGContextRef g = cur;
    CGContextSaveGState(g);
    CGContextTranslateCTM(g, cx + dx, py + dy);
    CGContextRotateCTM(g, rot * M_PI / 180);
    CGContextScaleCTM(g, sx, sy);
    CGContextClipToRect(g, CGRectMake(x0 - cx, oy - py, x1 - x0, tlh));
    CGContextSetAlpha(g, MIN(1, a));
    CGRect R = [self tlRect];
    drawImage(g, tli, CGRectOffset(R, -cx, -py));
    CGContextRestoreGState(g);
}

/* the picture with only some channels (glitch) */
- (CGImageRef)tinted:(BOOL)red CF_RETURNS_RETAINED {
    size_t n = (size_t)tpw * tph * 4;
    uint8_t *p = malloc(n);
    for (int yy = 0; yy < tph; yy++)
        for (int xx = 0; xx < tpw; xx++) {
            const uint8_t *s = tlpx + ((size_t)yy * tlcapW + xx) * 4;
            uint8_t *o = p + ((size_t)yy * tpw + xx) * 4;
            o[0] = red ? (uint8_t)(s[0] * .8f) : 0;
            o[1] = red ? 0 : (uint8_t)(s[1] * .8f);
            o[2] = red ? 0 : (uint8_t)(s[2] * .8f);
            o[3] = (uint8_t)(s[3] * .8f);
        }
    CGContextRef bc = CGBitmapContextCreate(p, tpw, tph, 8, tpw * 4, srgb(),
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGImageRef im = bc ? CGBitmapContextCreateImage(bc) : NULL;
    if (bc) CGContextRelease(bc);
    free(p);
    return im;
}

- (void)moving:(int)mo s:(NSString *)s line:(CTLineRef)line font:(NSFont *)f x:(float)x y:(float)y tw:(float)tw
        top:(float)top bot:(float)bot mid:(float)mid H:(float)H em:(float)em u:(float)u t:(float)t tier:(int)tier
        k:(float)k online:(BOOL)online c:(C3)c {
    float bl = y + f.ascender;
    [self slots:s line:line size:f.pointSize];
    [self layer:line x:x y:y base:bl tw:tw em:em u:u tier:tier k:k online:online top:top bot:bot H:H t:t c:c];
    CGContextRef g = cur;
    CGContextSetInterpolationQuality(g, kCGInterpolationLow);
    CGContextSetShouldAntialias(g, YES);
    float cr = c.r, cg = c.g, cb = c.b, cx = x + tw / 2, T = t + seed * .37f;
    int n = ns;
    switch (mo) {
        case 0: // wave
            for (int i = 0; i < n; i++) {
                float p = T * 4.2f - i * .55f;
                [self letter:i u:u dx:0 dy:-sinf(p) * 2.6f * u rot:cosf(p) * 5 sx:1 sy:1 a:1 py:mid];
            }
            return;
        case 1: {
            // drop
            float ph = fmodf(T, 6);
            if (ph > 2.6f) { [self whole]; return; }
            for (int i = 0; i < n; i++) {
                float q = ph - i * .06f, l0 = x + (s0[i] + s1[i]) / 2;
                if (q < 0 || q > 2) {
                    [self letter:i u:u dx:0 dy:0 rot:0 sx:1 sy:1 a:1 py:mid];
                    continue;
                }
                if (q < .45f) {
                    float e = q / .45f;
                    e *= e;
                    [self letter:i u:u dx:0 dy:e * 26 * u rot:e * 25 * (randomAt(i, 1) > .5f ? 1 : -1) sx:1 sy:1
                        a:1 - e py:mid];
                } else if (q >= .6f) {
                    float z = (q - .6f) / 1.3f;
                    [self letter:i u:u dx:0 dy:-(1 - bounce(z)) * 30 * u rot:0 sx:1 sy:1 a:MIN(1, (q - .6f) * 5)
                        py:mid];
                    if (fabsf(z - .364f) < .05f)
                        stamp(&front, SMOKE, cr, cg, cb, .5f, l0, bot + u, 18 * u, 7 * u, 0, 1);
                }
            }
            return;
        }
        case 2: {
            // explode
            float ph = fmodf(T, 5.5f);
            if (ph > 1.75f) { [self whole]; return; }
            float e = ph < .35f ? easeOut(ph / .35f) : ph < .75f ? 1 : 1 - easeOutBack((ph - .75f) / .8f);
            float drift = ph >= .35f && ph < .75f ? (ph - .35f) * .25f : 0;
            for (int i = 0; i < n; i++) {
                float an = randomAt(i, 2) * 6.283f, d = (18 + 22 * randomAt(i, 3)) * u * (1 + drift),
                    sp = (randomAt(i, 4) * 2 - 1) * 260;
                [self letter:i u:u dx:cosf(an) * d * e dy:sinf(an) * d * e * .8f rot:sp * e sx:1 + .25f * e
                    sy:1 + .25f * e a:1 py:mid];
            }
            if (ph < .2f) {
                float z = 1 - ph / .2f;
                stamp(&front, SPARK1, 1, 1, 1, z, cx, mid, tw + 40 * u, tw + 40 * u, T * 90, .6f);
                stamp(&front, LIGHT1, cr, cg, cb, z, cx, mid, tw + 60 * u, 4 * H, 0, 1);
            }
            if (ph > 1.15f && ph < 1.45f) {
                float z = 1 - fabsf(ph - 1.3f) / .15f;
                stamp(&front, STAR7, 1, 1, 1, z, cx, mid, 40 * u, 40 * u, T * 40, 1);
            }
            return;
        }
        case 3: {
            // shatter
            float ph = fmodf(T, 6);
            if (ph > 1.75f) { [self whole]; return; }
            float e, spin;
            if (ph < .12f) { e = .03f * sinf(ph * 90); spin = 0; }
            else if (ph < .55f) { e = easeOut((ph - .12f) / .43f); spin = e; }
            else if (ph < .95f) { e = 1 + .06f * sinf((ph - .55f) * 8); spin = 1 + (ph - .55f) * .4f; }
            else {
                float z = easeInOut((ph - .95f) / .65f);
                e = 1.06f * (1 - z); spin = 1.16f * (1 - z);
            }
            float ya = top - mid - 3 * u, yb = bot - mid + 4 * u;
            for (int i = 0; i < n; i++) {
                float l = s0[i] - u, r = s1[i] + u;
                if (r - l < 2) continue;
                float lc = (s0[i] + s1[i]) / 2;
                CGPoint cc = CGPointMake(l + (r - l) * (.35f + .3f * randomAt(i, 11)),
                    ya + (yb - ya) * (.35f + .3f * randomAt(i, 12)));
                float jx = randomAt(i, 13), jy = randomAt(i, 14), jz = randomAt(i, 15), jw = randomAt(i, 16);
                CGPoint ring[8] = { { l, ya }, { l + (r - l) * (.3f + .4f * jx), ya }, { r, ya },
                    { r, ya + (yb - ya) * (.3f + .4f * jy) }, { r, yb }, { l + (r - l) * (.3f + .4f * jz), yb },
                    { l, yb }, { l, ya + (yb - ya) * (.3f + .4f * jw) } };
                for (int j = 0; j < 8; j++) {
                    CGPoint t0 = cc, t1 = ring[j], t2 = ring[(j + 1) % 8];
                    float gx = (t0.x + t1.x + t2.x) / 3, gy = (t0.y + t1.y + t2.y) / 3, dx = gx - lc, dy = gy,
                        len = sqrtf(dx * dx + dy * dy) + .01f;
                    float d = (10 + 16 * randomAt(i * 8 + j, 5)) * u,
                        rot = (randomAt(i * 8 + j, 6) * 2 - 1) * 220 * spin;
                    float ox2 = dx / len * d * e + (randomAt(i * 8 + j, 7) - .5f) * 8 * u * e,
                        oy2 = dy / len * d * e * .8f + e * e * 5 * u;
                    float px = x + gx, py = mid + gy;
                    CGContextSaveGState(g);
                    CGContextTranslateCTM(g, px + ox2, py + oy2);
                    CGContextRotateCTM(g, rot * M_PI / 180);
                    CGContextTranslateCTM(g, -px, -py);
                    CGContextBeginPath(g);
                    CGContextMoveToPoint(g, x + t0.x, mid + t0.y);
                    CGContextAddLineToPoint(g, x + t1.x, mid + t1.y);
                    CGContextAddLineToPoint(g, x + t2.x, mid + t2.y);
                    CGContextClosePath(g);
                    CGContextClip(g);
                    [self whole];
                    CGContextRestoreGState(g);
                    if (e > .2f)
                        stamp(&front, DOT, cr, cg, cb, .35f * MIN(1, e), px + ox2, py + oy2, 7 * u, 7 * u, 0, 1);
                }
            }
            if (ph > .1f && ph < .3f) {
                float z = 1 - (ph - .1f) / .2f;
                for (int i = 0; i < n; i++)
                    stamp(&front, SPARK5, 1, 1, 1, z * .8f, x + (s0[i] + s1[i]) / 2, mid, 26 * u, 26 * u,
                        randomAt(i, 9) * 90, 1);
            }
            if (ph > 1.5f) {
                float z = 1 - (ph - 1.5f) / .25f;
                stamp(&front, LIGHT1, cr, cg, cb, z, cx, mid, tw + 40 * u, 3 * H, 0, 1);
            }
            return;
        }
        case 4: {
            // ash
            const float SW = 1.1f, LIFE = 1.4f, BACK = 4.2f;
            float ph = fmodf(T, 7.5f);
            if (ph > BACK + .1f) { [self whole]; return; }
            CGContextSaveGState(g);
            if (ph < 2.4f) {
                CGFloat a = x + ph / SW * tw;
                CGContextClipToRect(g, CGRectMake(a, oy - 40, ox + tlw + 4 - a, tlh + 80));
            } else {
                CGFloat b = x + (ph - (BACK - SW)) / SW * tw;
                CGContextClipToRect(g, CGRectMake(ox - 4, oy - 40, b - ox + 4, tlh + 80));
            }
            [self whole];
            CGContextRestoreGState(g);
            int stp = MAX(2, (int)lroundf(1.3f * u * sc));
            for (int gy = 0; gy < tph; gy += stp)
                for (int gx = 0; gx < tpw; gx += stp) {
                    const uint8_t *o = tlpx + ((size_t)gy * tlcapW + gx) * 4;
                    int al = o[3];
                    if (al < 100) continue;
                    float ptx = ox + gx / sc, pty = oy + gy / sc, xd = (ptx - x) / MAX(1, tw);
                    float life = ph < 2.4f ? ph - xd * SW : (BACK - ph) - (1 - xd) * SW;
                    if (life < 0 || life > LIFE) continue;
                    int hx = (int)(gx / sc * 1.0001f), hy = (int)(gy / sc * 1.0001f);
                    float h1 = randomAt(hx * 131 + hy, 1), h2 = randomAt(hx, hy * 7 + 3),
                        h3 = randomAt(hx + 5, hy + 9);
                    float px = ptx + (24 + 36 * h1) * u * life + sinf(life * 6 + h3 * 6) * 3 * u,
                        py = pty - (14 + 30 * h2) * u * life - life * life * 6 * u;
                    float a = 1 - life / LIFE;
                    a *= a;
                    float r = o[0] / (float)al, gg = o[1] / (float)al, b = o[2] / (float)al,
                        hot = MAX(0, 1 - life * 3);
                    stamp(&front, DOT, r * .6f + cr * .6f + hot, gg * .6f + cg * .6f + hot * .8f,
                        b * .6f + cb * .6f + hot * .5f, a * 1.1f, px, py, stp * 1.9f / sc, stp * 1.9f / sc, 0, 1);
                }
            return;
        }
        case 5: {
            // decode
            float ph = fmodf(T, 5);
            if (ph > 1.9f) { [self whole]; return; }
            static NSString *pool = @"#%&@$*+=?<>/\\{}[]~^ABCDEFGHJKLMNPQRSTUVWXYZ0123456789";
            C3 col = mix(WHITE, c, .55f);
            for (int i = 0; i < n; i++) {
                float on = i * .03f, off = .35f + i * .09f;
                if (ph < on || ph > off) {
                    float z = ph > off ? clamp01((ph - off) / .18f) : 1;
                    [self letter:i u:u dx:0 dy:0 rot:0 sx:1 + .3f * (1 - z) sy:1 + .3f * (1 - z) a:1 py:mid];
                    if (z < 1 && s1[i] - s0[i] >= .5f)
                        stamp(&front, DOT, cr, cg, cb, (1 - z) * .9f, x + (s0[i] + s1[i]) / 2, mid, 16 * u, 16 * u, 0,
                            1);
                    continue;
                }
                if (s1[i] - s0[i] < .5f) continue;
                unichar o = [s characterAtIndex:i];
                int q = (int)(T * 18) + i * 7;
                unichar ch;
                if (o >= 0xAC00 && o <= 0xD7A3) ch = (unichar)(0xAC00 + (int)(randomAt(q, i) * 11171));
                else ch = [pool characterAtIndex:(NSUInteger)(randomAt(q, i + 3) * (pool.length - 1))];
                CTLineRef cl = makeLine([NSString stringWithCharacters:&ch length:1], f);
                float cw = lineWidth(cl);
                fillLine(g, cl, x + (s0[i] + s1[i]) / 2 - cw / 2, bl, col, 1);
                CFRelease(cl);
                stamp(&front, DOT, cr, cg, cb, .25f, x + (s0[i] + s1[i]) / 2, mid, 12 * u, 12 * u, 0, 1);
            }
            return;
        }
        case 6: {
            // glitch
            float ph = fmodf(T, 3.4f);
            if (ph > .55f) { [self whole]; return; }
            int q = (int)(T * 22);
            float I = .35f + .65f * randomAt(q, 1);
            if (randomAt(q, 2) < .25f) { [self whole]; return; }
            float off = (2 + 3 * randomAt(q, 3)) * u * I;
            CGRect R = [self tlRect];
            CGImageRef red = [self tinted:YES], cyan = [self tinted:NO];
            if (red) { drawImage(g, red, CGRectOffset(R, -roundf(off), 0)); CGImageRelease(red); }
            if (cyan) { drawImage(g, cyan, CGRectOffset(R, roundf(off), 0)); CGImageRelease(cyan); }
            CGFloat yy = 0;
            int b = 0;
            while (yy < tlh - .01) {
                CGFloat hh = MAX(2, floor((.12f + .3f * randomAt(q, 10 + b)) * tlh));
                if (yy + hh > tlh) hh = tlh - yy;
                float dx = randomAt(q, 20 + b) > .55f ? roundf((randomAt(q, 30 + b) * 2 - 1) * 9 * u * I) : 0;
                CGContextSaveGState(g);
                CGContextClipToRect(g, CGRectMake(ox + dx - 2, oy + yy, tlw + 4, hh));
                drawImage(g, tli, CGRectOffset(R, dx, 0));
                CGContextRestoreGState(g);
                yy += hh;
                b++;
            }
            if (randomAt(q, 40) < .5f)
                stamp(&front, DOT, .7f, 1, 1, .5f, cx + (randomAt(q, 41) - .5f) * tw, top + randomAt(q, 42) * H,
                    tw * 1.4f, 2.2f * u, 0, 1);
            return;
        }
        case 7: {
            // orbit
            float ph = fmodf(T, 7);
            if (ph > 2.4f + n * .07f + .05f) { [self whole]; return; }
            float rx = tw / 2 + 18 * u, ry = H * .9f + 6 * u;
            float *ax = calloc(n, sizeof(float)), *ay = calloc(n, sizeof(float)), *scl = calloc(n, sizeof(float)),
                *al = calloc(n, sizeof(float)), *ro = calloc(n, sizeof(float)), *dep = calloc(n, sizeof(float));
            int *ord = calloc(n, sizeof(int));
            for (int i = 0; i < n; i++) {
                ord[i] = i;
                float q = clamp01((ph - i * .07f) / 2.4f), hx = x + (s0[i] + s1[i]) / 2;
                float env = MIN(1, MIN(q / .2f, (1 - q) / .2f));
                env = env * env * (3 - 2 * env);
                float th0 = acosf(MAX(-1, MIN(1, (hx - cx) / rx))), th = th0 - 6.283f * easeInOut(q);
                float ex = cx + cosf(th) * rx, ey = mid + sinf(th) * ry;
                ax[i] = (ex - hx) * env;
                ay[i] = (ey - mid) * env;
                dep[i] = sinf(th) * env;
                scl[i] = 1 + .3f * dep[i];
                al[i] = 1 - .45f * MAX(0, -dep[i]);
                ro[i] = cosf(th) * 18 * env;
                if (env > .05f && s1[i] - s0[i] >= .5f)
                    stamp(&front, DOT, cr, cg, cb, .4f * env, hx + ax[i], mid + ay[i], 14 * u, 14 * u, 0, 1);
            }
            for (int a = 1; a < n; a++) {
                int v = ord[a], b = a - 1;
                while (b >= 0 && dep[ord[b]] > dep[v]) { ord[b + 1] = ord[b]; b--; }
                ord[b + 1] = v;
            }      // far ones first
            for (int a = 0; a < n; a++) {
                int i = ord[a];
                [self letter:i u:u dx:ax[i] dy:ay[i] rot:ro[i] sx:scl[i] sy:scl[i] a:al[i] py:mid];
            }
            free(ax); free(ay); free(scl); free(al); free(ro); free(dep); free(ord);
            return;
        }
        case 8: {
            // vortex
            float ph = fmodf(T, 7.5f), span = 2.6f + n * .05f;
            if (ph > span + .05f) { [self whole]; return; }
            float act = MIN(1, MIN(ph / .4f, (span - ph) / .6f));
            if (act > 0) {
                stamp(&back, TWIRL3, cr, cg, cb, .7f * act, cx, top - 18 * u, 70 * u, 70 * u, T * 400, .45f);
                stamp(&front, TWIRL2, 1, 1, 1, .35f * act, cx, top - 18 * u, 40 * u, 40 * u, -T * 500, .45f);
            }
            for (int i = 0; i < n; i++) {
                float q = (ph - i * .05f) / 2.6f, hx = x + (s0[i] + s1[i]) / 2;
                if (q <= 0 || q >= 1) {
                    [self letter:i u:u dx:0 dy:0 rot:0 sx:1 sy:1 a:1 py:mid];
                    continue;
                }
                if (q < .55f) {
                    float sp = easeInOut(q / .55f), r0 = hx - cx, th = (r0 < 0 ? 3.1416f : 0) + sp * 6.283f * 2.5f,
                        rr = fabsf(r0) * (1 - sp) + 6 * u * sp;
                    float px = cx + cosf(th) * rr, py = mid + sinf(th) * rr * .3f - powf(sp, 1.3f) * 36 * u;
                    [self letter:i u:u dx:px - hx dy:py - mid rot:sp * 540 sx:1 - .5f * sp sy:1 - .5f * sp
                        a:1 - .4f * sp py:mid];
                } else {
                    float z = (q - .55f) / .45f, s2 = .5f + .5f * easeOut(z);
                    [self letter:i u:u dx:0 dy:-(1 - bounce(z)) * 40 * u rot:0 sx:s2 sy:s2 a:.6f + .4f * MIN(1, z * 3)
                        py:mid];
                }
            }
            return;
        }
        case 9: {
            // jelly
            float ph = fmodf(T, 2.4f);
            for (int i = 0; i < n; i++) {
                float d = ph * 9 - i;
                if (d <= 0 || d >= 1.4f) {
                    [self letter:i u:u dx:0 dy:0 rot:0 sx:1 sy:1 a:1 py:bot];
                    continue;
                }
                float w = sinf(M_PI * d / 1.4f), w2 = sinf(M_PI * 2 * d / 1.4f);
                [self letter:i u:u dx:0 dy:-MAX(0, w2) * 4 * u rot:0 sx:1 - .22f * w + .1f * MAX(0, -w2)
                    sy:1 + .4f * w - .25f * MAX(0, -w2) a:1 py:bot];
            }
            return;
        }
        case 10: {
            // melt
            float ph = fmodf(T, 6.5f), e = ph < 2.2f ? easeIn(ph / 2.2f) : ph < 2.8f ? 1
                : ph < 3.6f ? 1 - easeOutBack((ph - 2.8f) / .8f) : 0;
            if (fabsf(e) <= .001f) { [self whole]; return; }
            int cw = MAX(2, (int)lround(2 * sc));
            for (int xx = 0; xx < tpw; xx += cw) {
                int cwx = MIN(cw, tpw - xx);
                CGImageRef col = CGImageCreateWithImageInRect(tli, CGRectMake(xx, 0, cwx, tph));
                if (!col) continue;
                int hx = (int)(xx / sc);
                float nz = randomAt(hx / 3 + (int)seed, 4) * .5f + randomAt(hx / 7 + (int)seed, 5) * .5f,
                    drop = e * (6 + 24 * nz * nz) * u;
                drawImage(g, col, CGRectMake(ox + xx / sc, oy + drop * .3f, cwx / sc, tph / sc + drop));
                CGImageRelease(col);
                if (drop > 12 * u && hx % 6 < 2)
                    stamp(&front, DOT, cr, cg, cb, .35f * clamp01(e), ox + xx / sc, oy + tlh * .78f + drop, 6 * u,
                        9 * u, 0, 1);
            }
            return;
        }
        case 11: {
            // slice
            float ph = fmodf(T, 5);
            if (ph > 1.6f) { [self whole]; return; }
            float ang = -12 * M_PI / 180, dx = cosf(ang), dy = sinf(ang), nx = -dy, ny = dx;
            if (ph < .2f) {
                [self whole];
                float z = ph / .2f, bx = x - 20 * u + (tw + 40 * u) * z, by = mid + (bx - cx) * dy / dx;
                stamp(&front, FLARE, 1, 1, 1, 1, bx, by, 70 * u, 6 * u, ang * 57.3f, 1);
                stamp(&front, SPARK1, cr, cg, cb, .8f, bx, by, 16 * u, 16 * u, T * 300, 1);
                return;
            }
            float e = ph < .45f ? easeOut((ph - .2f) / .25f) : ph < 1.15f ? 1 + .05f * sinf((ph - .45f) * 9)
                : 1 - easeIn((ph - 1.15f) / .25f);
            if (ph >= 1.4f) e = 0;
            float L = tw + 200 * u, gap = 5 * u * e, slide = 9 * u * e;
            for (int half = 0; half < 2; half++) {
                float sgn = half == 0 ? -1 : 1;
                CGPoint a = CGPointMake(cx - dx * L, mid - dy * L), b = CGPointMake(cx + dx * L, mid + dy * L);
                CGPoint a2 = CGPointMake(a.x + nx * L * sgn, a.y + ny * L * sgn),
                    b2 = CGPointMake(b.x + nx * L * sgn, b.y + ny * L * sgn);
                float mx = dx * slide * sgn + nx * gap * sgn, my = dy * slide * sgn + ny * gap * sgn;
                CGContextSaveGState(g);
                CGContextTranslateCTM(g, mx, my);
                CGContextBeginPath(g);
                CGContextMoveToPoint(g, a.x, a.y);
                CGContextAddLineToPoint(g, b.x, b.y); CGContextAddLineToPoint(g, b2.x, b2.y);
                CGContextAddLineToPoint(g, a2.x, a2.y);
                CGContextClosePath(g);
                CGContextClip(g);
                [self whole];
                CGContextRestoreGState(g);
                if (e > .05f)
                    stamp(&front, FLARE, cr, cg, cb, .6f * clamp01(e), cx + mx, mid + my, tw + 30 * u, 3 * u,
                        ang * 57.3f, 1);
            }
            if (ph > 1.35f) {
                float z = 1 - fabsf(ph - 1.45f) / .12f;
                if (z > 0) {
                    stamp(&front, FLARE, 1, 1, 1, z, cx, mid, tw * 2 + 40 * u, 10 * u, ang * 57.3f, 1);
                    stamp(&front, LIGHT1, cr, cg, cb, z, cx, mid, tw + 40 * u, 3 * H, 0, 1);
                }
            }
            return;
        }
    }
    [self whole];
}
@end
