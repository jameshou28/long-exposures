import { useEffect, useRef, useState, type ReactNode, type CSSProperties } from "react";

const EASE = "cubic-bezier(0.22, 1, 0.36, 1)";

function ApertureMark({ className = "" }: { className?: string }) {
  return (
    <svg viewBox="0 0 100 100" className={className} aria-hidden>
      <circle cx="50" cy="50" r="45" fill="none" stroke="currentColor" strokeWidth="2" opacity="0.55" />
      {[0, 60, 120, 180, 240, 300].map((a) => (
        <path key={a} d="M50 10 L77 53 L50 53 Z" fill="currentColor" opacity="0.9" transform={`rotate(${a} 50 50)`} />
      ))}
      <polygon points="50,41 57.8,45.5 57.8,54.5 50,59 42.2,54.5 42.2,45.5" fill="#0b0c0e" />
    </svg>
  );
}

function Glyph({ d, className = "" }: { d: string; className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="none" stroke="currentColor" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <path d={d} />
    </svg>
  );
}


function Mono({ children, className = "", style }: { children: ReactNode; className?: string; style?: CSSProperties }) {
  return <span className={`font-mono text-[10px] uppercase tracking-[0.14em] ${className}`} style={style}>{children}</span>;
}

function Nav() {
  const [open, setOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 8);
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  return (
    <>
      <header
        className="fixed inset-x-0 top-0 z-[var(--z-nav)] border-b transition-colors duration-500"
        style={{
          transitionTimingFunction: EASE,
          backgroundColor: scrolled ? "rgba(11,12,14,0.86)" : "transparent",
          borderColor: scrolled ? "var(--color-line)" : "transparent",
          backdropFilter: scrolled ? "blur(10px)" : "none",
        }}
      >
        <div className="mx-auto flex max-w-7xl items-center justify-between px-5 py-3.5 sm:px-8">
          <a href="#top" className="flex items-center gap-2.5">
            <ApertureMark className="h-6 w-6 text-signal" />
            <span className="font-display text-xl font-extrabold leading-none text-ink">
              Lapse
            </span>
          </a>

          <div className="hidden md:block">
            <AppStoreBadge size="compact" />
          </div>

          <button
            aria-label="Toggle menu"
            aria-expanded={open}
            onClick={() => setOpen((v) => !v)}
            className="relative flex h-9 w-9 items-center justify-center border border-line-bright bg-panel md:hidden"
          >
            <span className="absolute h-px w-4 bg-ink transition-all duration-500" style={{ transform: open ? "rotate(45deg)" : "translateY(-3px)", transitionTimingFunction: EASE }} />
            <span className="absolute h-px w-4 bg-ink transition-all duration-300" style={{ opacity: open ? 0 : 1 }} />
            <span className="absolute h-px w-4 bg-ink transition-all duration-500" style={{ transform: open ? "rotate(-45deg)" : "translateY(3px)", transitionTimingFunction: EASE }} />
          </button>
        </div>
      </header>

      <div
        className="fixed inset-0 z-[var(--z-overlay)] flex flex-col justify-center gap-2 bg-base/95 px-6 backdrop-blur-md transition-opacity duration-400 md:hidden"
        style={{ opacity: open ? 1 : 0, pointerEvents: open ? "auto" : "none", transitionTimingFunction: EASE }}
      >
        <a href="#get" onClick={() => setOpen(false)} className="inline-flex w-max items-center gap-2 bg-signal px-5 py-3 text-sm font-semibold text-base">
          Get the app
        </a>
      </div>
    </>
  );
}

function BeforeAfterSlider({
  before,
  after,
  beforeAlt,
  afterAlt,
  beforeLabel,
  afterLabel,
}: {
  before: string;
  after: string;
  beforeAlt: string;
  afterAlt: string;
  beforeLabel: string;
  afterLabel: string;
}) {
  const [pos, setPos] = useState(50); 
  const frameRef = useRef<HTMLDivElement | null>(null);
  const dragging = useRef(false);

  useEffect(() => {
    const setFromClientX = (clientX: number) => {
      const el = frameRef.current;
      if (!el) return;
      const r = el.getBoundingClientRect();
      const t = Math.min(100, Math.max(0, ((clientX - r.left) / r.width) * 100));
      setPos(t);
    };
    const move = (e: PointerEvent) => {
      if (!dragging.current) return;
      e.preventDefault();
      setFromClientX(e.clientX);
    };
    const up = () => (dragging.current = false);
    window.addEventListener("pointermove", move, { passive: false });
    window.addEventListener("pointerup", up);
    return () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
    };
  }, []);

  const onKey = (e: React.KeyboardEvent) => {
    const step = e.shiftKey ? 10 : 4;
    if (e.key === "ArrowLeft") { e.preventDefault(); setPos((p) => Math.max(0, p - step)); }
    if (e.key === "ArrowRight") { e.preventDefault(); setPos((p) => Math.min(100, p + step)); }
  };

  return (
    <div className="border border-line bg-panel">
      <div
        ref={frameRef}
        className="relative w-full touch-none select-none overflow-hidden bg-base"
        style={{ aspectRatio: "9 / 16", maxHeight: "70vh" }}
      >
        <img src={after} alt={afterAlt} draggable={false} className="absolute inset-0 h-full w-full object-contain" />
        <div className="absolute inset-0" style={{ clipPath: `inset(0 ${100 - pos}% 0 0)` }}>
          <img src={before} alt={beforeAlt} draggable={false} className="absolute inset-0 h-full w-full object-contain" />
        </div>

        <span className="pointer-events-none absolute left-3 top-3 bg-base/70 px-2 py-1 backdrop-blur-sm">
          <Mono className="text-ink-2">{beforeLabel}</Mono>
        </span>
        <span className="pointer-events-none absolute right-3 top-3 bg-base/70 px-2 py-1 backdrop-blur-sm">
          <Mono className="text-signal-soft">{afterLabel}</Mono>
        </span>
        <div className="pointer-events-none absolute inset-y-0" style={{ left: `${pos}%`, transform: "translateX(-50%)" }}>
          <div className="absolute inset-y-0 left-1/2 w-px -translate-x-1/2 bg-signal/90 shadow-[0_0_12px_rgba(45,140,255,0.6)]" />
          <button
            role="slider"
            aria-label="Reveal aligned vs unaligned"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={Math.round(pos)}
            tabIndex={0}
            onKeyDown={onKey}
            onPointerDown={(e) => {
              (e.target as HTMLElement).setPointerCapture?.(e.pointerId);
              dragging.current = true;
            }}
            className="pointer-events-auto absolute top-1/2 left-1/2 flex h-11 w-11 -translate-x-1/2 -translate-y-1/2 cursor-ew-resize items-center justify-center rounded-full border border-signal bg-base/90 outline-none ring-signal-soft backdrop-blur-sm focus-visible:ring-2"
          >
            <Glyph d="M10 8 L6 12 L10 16 M14 8 L18 12 L14 16" className="h-5 w-5 text-signal-soft" />
          </button>
        </div>
      </div>

      <p className="border-t border-line px-4 py-3 text-[13px] text-ink-2 sm:px-5">
        <span className="block">Left: frames blended as shot. Hand shake smears the whole scene.</span>
        <span className="block">Right: Align frames on. The street is sharp and the car lights still trail.</span>
      </p>
    </div>
  );
}

function HeroResult({
  src,
  alt,
  frames,
  exposure,
}: {
  src: string;
  alt: string;
  frames: number;
  exposure: string;
}) {
  return (
    <figure className="group relative overflow-hidden border border-line bg-panel-2">
      <figcaption className="flex items-center justify-between border-b border-line bg-panel px-4 py-2.5 sm:px-5">
        <Mono className="text-ink-3">From one Live Photo</Mono>
        <span className="flex items-baseline gap-1.5">
          <span className="font-mono text-base font-medium tabular-nums text-signal-soft">{frames}</span>
          <Mono className="text-ink-3">frames blended</Mono>
        </span>
      </figcaption>

      <div className="relative" style={{ aspectRatio: "3 / 4" }}>
                  <img
          src={src}
          alt={alt}
          className="h-full w-full object-cover transition-transform duration-[1400ms] group-hover:scale-[1.03]"
          style={{ transitionTimingFunction: EASE }}
        />

        <span className="pointer-events-none absolute bottom-3 right-3 bg-base/70 px-2 py-1 backdrop-blur-sm">
          <Mono className="tabular-nums text-ink-2">{exposure}</Mono>
        </span>
      </div>
    </figure>
  );
}

// modes

const MODES = [
  {
    id: "average",
    name: "Average",
    use: "Motion blur",
    body: "Averages the frames together. Moving water goes misty, clouds smear across the sky, and people walking through mostly disappear.",
  },
  {
    id: "lighten",
    name: "Lighten",
    use: "Light trails",
    body: "Keeps the brightest value for each pixel. Headlights turn into long ribbons and stars draw arcs.",
  },
  {
    id: "darken",
    name: "Darken",
    use: "Removes bright movers",
    body: "Keeps the darkest value. Handy for pulling people out of a sunny plaza, or getting some shadow back in a scene that's too bright.",
  },
];

function ModeSwitch() {
  const [active, setActive] = useState(0);

  return (
    <div className="overflow-hidden border border-line bg-panel">
      <div className="grid gap-px bg-line lg:grid-cols-3">
        {MODES.map((m, i) => {
          const on = i === active;
          return (
            <button
              key={m.id}
              onClick={() => setActive(i)}
              className="flex flex-col gap-4 bg-panel p-7 text-left transition-colors duration-300 sm:p-8"
              style={{ transitionTimingFunction: EASE }}
            >
              <span className="flex items-center gap-3">
                <span
                  className="h-2 w-2 rounded-full transition-all duration-300"
                  style={{ backgroundColor: on ? "var(--color-signal)" : "var(--color-line-bright)", boxShadow: on ? "0 0 10px var(--color-signal)" : "none" }}
                />
                <span
                  className="font-display text-2xl font-bold transition-colors duration-300"
                  style={{ color: on ? "var(--color-ink)" : "var(--color-ink-3)" }}
                >
                  {m.name}
                </span>
                <Mono className="ml-auto" style={{ color: on ? "var(--color-signal-soft)" : "var(--color-ink-3)" }}>{m.use}</Mono>
              </span>
              <p
                className="text-[14px] leading-relaxed transition-colors duration-300"
                style={{ color: on ? "var(--color-ink-2)" : "var(--color-ink-3)" }}
              >
                {m.body}
              </p>
            </button>
          );
        })}
      </div>
    </div>
  );
}

// page

// 45 evenly spaced frames of a ~3s Live Photo, pre-aligned offline (the web can't run the app's
// registration), packed into one 9x5 sprite so it's a single request.
const SPRITE = "/frames/sprite.jpg";
const COLS = 9;
const ROWS = 5;
const N = 45;
const FW = 360;
const FH = 480;
const THUMBS = 15; // strip shows every 3rd frame; handles still step through all N
type BlendMode = "average" | "lighten" | "darken";
const BLEND_MODES: { id: BlendMode; name: string }[] = [
  { id: "darken", name: "Darken" },
  { id: "average", name: "Average" },
  { id: "lighten", name: "Lighten" },
];

const TO_LINEAR = Float32Array.from({ length: 256 }, (_, i) => {
  const c = i / 255;
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
});
const TO_SRGB = Uint8ClampedArray.from({ length: 4096 }, (_, i) => {
  const l = i / 4095;
  return Math.round(255 * (l <= 0.0031308 ? l * 12.92 : 1.055 * l ** (1 / 2.4) - 0.055));
});

// Same math as the app's Metal kernels: average in linear light; min/max are order-preserving so bytes are fine.
// ponytail: plain JS over all pixels, ~0.1-0.2s for the full 45-frame average on a laptop. If drags feel laggy
// on phones, blend at half resolution while dragging or move this to a WebGL shader.
function blend(frames: Uint8ClampedArray[], lo: number, hi: number, mode: BlendMode, out: Uint8ClampedArray) {
  const len = out.length;
  if (mode === "average") {
    const acc = new Float32Array(len);
    for (let f = lo; f <= hi; f++) {
      const d = frames[f];
      for (let i = 0; i < len; i++) acc[i] += TO_LINEAR[d[i]];
    }
    const k = 4095 / (hi - lo + 1);
    for (let i = 0; i < len; i += 4) {
      out[i] = TO_SRGB[(acc[i] * k) | 0];
      out[i + 1] = TO_SRGB[(acc[i + 1] * k) | 0];
      out[i + 2] = TO_SRGB[(acc[i + 2] * k) | 0];
      out[i + 3] = 255;
    }
    return;
  }
  out.set(frames[lo]);
  const pick = mode === "lighten" ? Math.max : Math.min;
  for (let f = lo + 1; f <= hi; f++) {
    const d = frames[f];
    for (let i = 0; i < len; i++) out[i] = pick(out[i], d[i]);
  }
}

function useFrames() {
  const [frames, setFrames] = useState<Uint8ClampedArray[] | null>(null);
  useEffect(() => {
    const img = new Image();
    img.src = SPRITE;
    img.onload = () => {
      const c = document.createElement("canvas");
      c.width = FW;
      c.height = FH;
      const ctx = c.getContext("2d", { willReadFrequently: true });
      if (!ctx) return;
      const out: Uint8ClampedArray[] = [];
      for (let i = 0; i < N; i++) {
        ctx.drawImage(img, (i % COLS) * FW, Math.floor(i / COLS) * FH, FW, FH, 0, 0, FW, FH);
        out.push(ctx.getImageData(0, 0, FW, FH).data);
      }
      setFrames(out);
    };
  }, []);
  return frames;
}

function FramePicker({ children }: { children: ReactNode }) {
  const frames = useFrames();
  const [range, setRange] = useState<[number, number]>([6, 38]);
  const [mode, setMode] = useState<BlendMode>("average");
  const canvas = useRef<HTMLCanvasElement>(null);
  const strip = useRef<HTMLDivElement>(null);
  const dragging = useRef<0 | 1 | null>(null);

  useEffect(() => {
    if (!frames || !canvas.current) return;
    const ctx = canvas.current.getContext("2d");
    if (!ctx) return;
    // rAF coalesces a burst of drag events into one blend per frame.
    const id = requestAnimationFrame(() => {
      const img = ctx.createImageData(FW, FH);
      blend(frames, range[0], range[1], mode, img.data);
      ctx.putImageData(img, 0, 0);
    });
    return () => cancelAnimationFrame(id);
  }, [frames, range, mode]);

  const frameAt = (clientX: number) => {
    const r = strip.current?.getBoundingClientRect();
    if (!r) return 0;
    return Math.max(0, Math.min(N - 1, Math.floor(((clientX - r.left) / r.width) * N)));
  };
  const moveHandle = (h: 0 | 1, f: number) =>
    setRange(([lo, hi]) => (h === 0 ? [Math.min(f, hi), hi] : [lo, Math.max(f, lo)]));

  const onPointerDown = (e: React.PointerEvent) => {
    const f = frameAt(e.clientX);
    const h = Math.abs(f - range[0]) <= Math.abs(f - range[1]) ? 0 : 1;
    dragging.current = h;
    e.currentTarget.setPointerCapture(e.pointerId);
    moveHandle(h, f);
  };
  const onPointerMove = (e: React.PointerEvent) => {
    if (dragging.current !== null) moveHandle(dragging.current, frameAt(e.clientX));
  };
  const onKey = (h: 0 | 1) => (e: React.KeyboardEvent) => {
    const step = e.key === "ArrowLeft" || e.key === "ArrowDown" ? -1 : e.key === "ArrowRight" || e.key === "ArrowUp" ? 1 : 0;
    if (!step) return;
    e.preventDefault();
    setRange((r) => {
      const f = Math.max(0, Math.min(N - 1, r[h] + step));
      return h === 0 ? [Math.min(f, r[1]), r[1]] : [r[0], Math.max(f, r[0])];
    });
  };

  const left = `${(range[0] / N) * 100}%`;
  const right = `${((N - 1 - range[1]) / N) * 100}%`;
  const count = range[1] - range[0] + 1;

  return (
    <div className="grid gap-10 lg:grid-cols-[1fr_minmax(0,420px)] lg:gap-x-16 lg:gap-y-10">
      <div className="lg:col-start-1 lg:row-start-1">{children}</div>
      <figure className="lg:col-start-2 lg:row-span-2 lg:row-start-1 lg:self-center">
        <div className="relative overflow-hidden border border-line bg-black" style={{ aspectRatio: "3 / 4" }}>
          <canvas
            ref={canvas}
            width={FW}
            height={FH}
            className="h-full w-full"
            role="img"
            aria-label={`Long exposure of a busy street with scooters, blended from ${count} frames in ${mode} mode`}
          />
          {!frames && <div className="absolute inset-0 grid place-items-center text-[13px] text-ink-3">Loading frames</div>}
        </div>
        <figcaption className="mt-3 flex justify-between text-[13px] text-ink-3">
          <span>{count} frames blended</span>
          <span>~{(count * 2 / 30).toFixed(1)}s of motion</span>
        </figcaption>
      </figure>
      <div className="lg:col-start-1 lg:row-start-2">
        <div className="mb-5 inline-flex border border-line bg-panel" role="radiogroup" aria-label="Blend mode">
          {BLEND_MODES.map((m) => {
            const on = m.id === mode;
            return (
              <button
                key={m.id}
                role="radio"
                aria-checked={on}
                onClick={() => setMode(m.id)}
                className="px-4 py-2 text-[14px] font-medium transition-colors duration-300"
                style={{
                  transitionTimingFunction: EASE,
                  backgroundColor: on ? "var(--color-signal)" : "transparent",
                  color: on ? "#fff" : "var(--color-ink-2)",
                }}
              >
                {m.name}
              </button>
            );
          })}
        </div>
        <div className="border border-line bg-black p-3 sm:p-4">
          <div
            ref={strip}
            className="relative cursor-ew-resize touch-none select-none"
            onPointerDown={onPointerDown}
            onPointerMove={onPointerMove}
            onPointerUp={() => (dragging.current = null)}
            onPointerCancel={() => (dragging.current = null)}
          >
            <div className="flex">
              {Array.from({ length: THUMBS }, (_, t) => t * (N / THUMBS)).map((i) => (
                <div
                  key={i}
                  className="min-w-0 flex-1"
                  style={{
                    aspectRatio: "3 / 4",
                    backgroundImage: `url(${SPRITE})`,
                    backgroundSize: `${COLS * 100}% ${ROWS * 100}%`,
                    backgroundPosition: `${((i % COLS) / (COLS - 1)) * 100}% ${(Math.floor(i / COLS) / (ROWS - 1)) * 100}%`,
                  }}
                />
              ))}
            </div>
            <div className="pointer-events-none absolute inset-y-0 left-0 bg-black/70" style={{ width: left }} />
            <div className="pointer-events-none absolute inset-y-0 right-0 bg-black/70" style={{ width: right }} />
            <div className="pointer-events-none absolute -inset-y-1.5 rounded border-2 border-signal" style={{ left, right }}>
              {([0, 1] as const).map((h) => (
                <span
                  key={h}
                  role="slider"
                  tabIndex={0}
                  aria-label={h === 0 ? "First frame" : "Last frame"}
                  aria-valuemin={1}
                  aria-valuemax={N}
                  aria-valuenow={range[h] + 1}
                  onKeyDown={onKey(h)}
                  className={`pointer-events-auto absolute top-1/2 h-3/5 w-3 -translate-y-1/2 rounded-sm bg-signal outline-none focus-visible:ring-2 focus-visible:ring-ink ${h === 0 ? "-left-[8px]" : "-right-[8px]"}`}
                />
              ))}
            </div>
          </div>
        </div>
        <div className="mt-3 flex justify-between text-[13px] text-ink-3">
          <span>
            Frames {range[0] + 1} to {range[1] + 1} of {N}
          </span>
          <span>Drag either end</span>
        </div>
      </div>
    </div>
  );
}

const CONTROLS = [
  { name: "Align", body: "Lines every frame up with the middle one, so a handheld shot keeps a sharp background while cars and people still blur." },
  { name: "Smooth motion", body: "Fills the gaps between frames so a fast subject turns into one trail instead of a row of copies." },
  { name: "Match exposure", body: "Evens out the brightness changes between frames so the blend doesn't pulse." },
  { name: "Hold to compare", body: "Press and hold the preview to see one plain frame. Let go to see the exposure again." },
  { name: "Time-lapse video", body: "Exports a short video of the exposure building up one frame at a time." },
];

export function LandingPage() {
  return (
    <div id="top" className="grain relative">
      <Nav />

      <main>
        <section className="mx-auto max-w-7xl px-5 pt-28 sm:px-8 sm:pt-32 md:pt-40">
          <div className="grid items-center gap-10 lg:grid-cols-12 lg:gap-12">
            <div className="lg:col-span-7">
              <div>
                <h1 className="font-display text-[clamp(3rem,9vw,5.75rem)] font-extrabold leading-[0.92] text-ink">
                  The long exposure
                  <br />
                  was already in
                  <br />
                  <span className="text-signal">your Live Photos.</span>
                </h1>
              </div>
              <div className="mt-7">
                <p className="prose-pretty text-[17px] leading-relaxed text-ink-2">
                  Pick a Live Photo or video you already shot, choose which frames to keep, and
                  Lapse blends them into a single photo. Water goes soft and car lights
                  stretch into streaks. You don't need a tripod.
                </p>
              </div>
              <div className="mt-9">
                <AppStoreBadge />
              </div>
            </div>

            <div className="lg:col-span-5">
              <HeroResult
                src="/exposures/hero.jpg"
                alt="View of a busy street at night"
                frames={167}
                exposure="15s"
              />
            </div>
          </div>

        </section>

        <section id="frames" className="mx-auto max-w-7xl px-5 py-28 sm:px-8 md:py-36">
          <FramePicker>
            <h2 className="max-w-[18ch] font-display text-[clamp(2.25rem,5vw,3.5rem)] font-bold leading-[0.98] text-ink">
              Photos gives you one take. Here you pick the frames.
            </h2>
            <p className="prose-pretty mt-6 text-[18px] leading-relaxed text-ink-2">
            <strong className="font-semibold text-ink">Open</strong> a Live Photo or video,{" "}
            <strong className="font-semibold text-ink">drag the two handles</strong> to the frames you want,{" "}
            <strong className="font-semibold text-ink">pick a blend mode</strong> and watch the preview change, then{" "}
            <strong className="font-semibold text-ink">save</strong> it at full resolution.
          </p>
          </FramePicker>
        </section>

        <section id="control" className="mx-auto max-w-7xl px-5 py-28 sm:px-8 md:py-36">
          <div className="grid items-center gap-12 lg:grid-cols-[minmax(0,0.8fr)_1fr] lg:gap-16">
            <BeforeAfterSlider
              before="/screenshots/align-off.png"
              after="/screenshots/align-on.png"
              beforeAlt="Lapse editor with Align frames off. The blended night street is smeared and doubled from hand shake."
              afterAlt="Lapse editor with Align frames on. The same night street is sharp, with clean light trails from the cars."
              beforeLabel="Align off"
              afterLabel="Align on"
            />
            <div>
              <h2 className="mb-8 font-display text-[clamp(2.25rem,5vw,3.5rem)] font-bold leading-[0.98] text-ink">
                The controls
              </h2>
              <dl className="border-t border-line">
                {CONTROLS.map((c) => (
                  <div key={c.name} className="grid gap-2 border-b border-line py-5 sm:grid-cols-[170px_1fr] sm:gap-6">
                    <dt className="font-display text-2xl font-bold leading-tight text-ink">{c.name}</dt>
                    <dd className="m-0 text-[15px] leading-relaxed text-ink-2">{c.body}</dd>
                  </div>
                ))}
              </dl>
            </div>
          </div>

          <div className="mt-20">
            <ModeSwitch />
          </div>


          <div className="mt-px border border-t-0 border-line bg-panel p-7 sm:p-10">
            <h3 className="font-display text-[clamp(1.75rem,4vw,2.75rem)] font-bold leading-tight text-ink">
              Or record a clip in the app.
            </h3>
            <p className="prose-pretty mt-4 max-w-2xl text-[15px] leading-relaxed text-ink-2">
              The built-in camera locks exposure and white balance when you hit record, so every
              frame comes out the same brightness and color. Those clips give the cleanest blends.
            </p>
          </div>
        </section>

        {/* get */}
        <section id="get" className="mx-auto max-w-7xl px-5 py-28 sm:px-8 md:py-40">
          <div className="flex flex-col items-start gap-8 border-t border-line pt-16 md:flex-row md:items-end md:justify-between">
            <div>
              <h2 className="font-display text-[clamp(2.75rem,8vw,6rem)] font-extrabold leading-[0.9] text-ink">
                Try it on an old
                <br />
                Live Photo.
              </h2>
              <p className="prose-pretty mt-6 text-[16px] leading-relaxed text-ink-2">
                It's free and works on any iPhone running iOS 17 or later.
              </p>
            </div>
            <AppStoreBadge size="large" />
          </div>
        </section>

        <footer className="border-t border-line">
          <div className="mx-auto flex max-w-7xl flex-col gap-6 px-5 py-10 sm:flex-row sm:items-center sm:justify-between sm:px-8">
            <div className="flex items-center gap-2.5">
              <ApertureMark className="h-5 w-5 text-signal" />
              <span className="font-display text-lg font-bold text-ink">Lapse</span>
            </div>
            <span className="text-[13px] text-ink-3">For iPhone, iOS 17 and up</span>
            <div className="flex items-center gap-6 text-[13px] text-ink-2">
              <a href="/privacy.html" className="transition-colors hover:text-ink">Privacy</a>
              <a href="mailto:james.william.hou@gmail.com" className="transition-colors hover:text-ink">Support</a>
            </div>
          </div>
        </footer>
      </main>
    </div>
  );
}

function AppStoreBadge({ size = "default" }: { size?: "compact" | "default" | "large" }) {
  const pad = size === "large" ? "px-6 py-4" : size === "compact" ? "px-3 py-1.5" : "px-5 py-3";
  const gap = size === "compact" ? "gap-2" : "gap-3";
  const logo = size === "large" ? "h-8 w-8" : size === "compact" ? "h-5 w-5" : "h-7 w-7";
  const kicker = size === "compact" ? "text-[8px]" : "text-[10px]";
  const word = size === "large" ? "text-2xl" : size === "compact" ? "text-base" : "text-xl";
  return (
    <a
      href="https://github.com/jameshou28/long-exposures/releases/tag/1.2"
      target="_blank"
      rel="noopener noreferrer"
      aria-label="Download Lapse from GitHub Releases"
      className={`group inline-flex items-center ${gap} border border-line-bright bg-ink text-base transition-all duration-300 hover:border-signal active:scale-[0.98] ${pad}`}
      style={{ transitionTimingFunction: EASE }}
    >
      <svg viewBox="0 0 24 24" className={logo} fill="currentColor" aria-hidden>
        <path d="M12 2C6.477 2 2 6.477 2 12c0 4.418 2.865 8.166 6.839 9.489.5.092.682-.217.682-.482 0-.237-.009-.868-.013-1.703-2.782.604-3.369-1.342-3.369-1.342-.454-1.154-1.11-1.462-1.11-1.462-.908-.62.069-.608.069-.608 1.003.07 1.531 1.03 1.531 1.03.892 1.529 2.341 1.087 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.11-4.555-4.943 0-1.091.39-1.984 1.029-2.683-.103-.253-.446-1.27.098-2.647 0 0 .84-.269 2.75 1.025A9.578 9.578 0 0 1 12 6.836a9.59 9.59 0 0 1 2.504.337c1.909-1.294 2.747-1.025 2.747-1.025.546 1.377.202 2.394.1 2.647.64.699 1.028 1.592 1.028 2.683 0 3.842-2.339 4.687-4.566 4.935.359.309.678.919.678 1.852 0 1.336-.012 2.415-.012 2.741 0 .267.18.579.688.481C19.138 20.163 22 16.418 22 12c0-5.523-4.477-10-10-10z" />
      </svg>
      <span className="flex flex-col leading-none">
        <span className={`${kicker} font-medium opacity-70`}>Download from</span>
        <span className={`font-display font-bold ${word}`}>GitHub</span>
      </span>
    </a>
  );
}
