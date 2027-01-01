function ApertureMark({ className = "" }: { className?: string }) {
  return (
    <svg viewBox="0 0 100 100" className={className} aria-hidden>
      <circle cx="50" cy="50" r="45" fill="none" stroke="currentColor" strokeWidth="2" opacity="0.55" />
      {[0, 60, 120, 180, 240, 300].map((a) => (
        <path key={a} d="M50 10 L77 53 L50 53 Z" fill="currentColor" opacity="0.9" transform={`rotate(${a} 50 50)`} />
      ))}
      <polygon points="50,41 57.8,45.5 57.8,54.5 50,59 42.2,45.5 42.2,45.5" fill="#0b0c0e" />
    </svg>
  );
}

const LAST_UPDATED = "January 1, 2027";

const SECTIONS: { heading: string; body: string }[] = [
  {
    heading: "No data collected",
    body: "Lapse doesn't collect or share any personal data. There are no accounts, no analytics and no tracking.",
  },
  {
    heading: "Everything stays on your device",
    body: "All the processing happens on your phone. The app opens your photo library or camera only when you import or record a clip, and nothing you make is uploaded anywhere.",
  },
  {
    heading: "Where your images live",
    body: "Saved images go to your Photos library (if you allow it) and to the app's own library on your phone. Lapse also keeps a copy of the part of the clip you used, so you can edit the exposure again. You can turn that off in Settings. Deleting the app deletes all of it.",
  },
];

export function PrivacyPage() {
  return (
    <div className="relative min-h-[100dvh] bg-base text-ink">
      <header className="border-b border-line">
        <div className="mx-auto flex max-w-3xl items-center justify-between px-5 py-4 sm:px-8">
          <a href="/" className="flex items-center gap-2.5">
            <ApertureMark className="h-6 w-6 text-signal" />
            <span className="font-display text-xl font-extrabold leading-none text-ink">Lapse</span>
          </a>
          <a
            href="/"
            className="group inline-flex items-center gap-2 text-[13px] text-ink-2 transition-colors duration-300 hover:text-ink"
          >
            <svg viewBox="0 0 24 24" className="h-3.5 w-3.5" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
              <path d="M15 6 L9 12 L15 18" />
            </svg>
            Back to site
          </a>
        </div>
      </header>

      <main className="mx-auto max-w-3xl px-5 py-20 sm:px-8 sm:py-28">
        <h1 className="font-display text-[clamp(2.5rem,7vw,4rem)] font-extrabold leading-[0.95] text-ink">
          Your photos never leave your phone.
        </h1>
        <p className="mt-4 text-[13px] text-ink-3">
          Privacy policy, last updated {LAST_UPDATED}
        </p>

        <div className="mt-14 flex flex-col divide-y divide-line border-y border-line">
          {SECTIONS.map((s) => (
            <section key={s.heading} className="grid gap-3 py-8 sm:grid-cols-[minmax(0,0.8fr)_minmax(0,1.4fr)] sm:gap-10">
              <h2 className="font-display text-2xl font-bold leading-tight text-ink">{s.heading}</h2>
              <p className="text-[15px] leading-relaxed text-ink-2" style={{ textWrap: "pretty", maxWidth: "68ch" }}>
                {s.body}
              </p>
            </section>
          ))}
        </div>

        <div className="mt-12 flex flex-col gap-2">
          <span className="text-[15px] text-ink-2">Questions? Email me.</span>
          <a
            href="mailto:james.william.hou@gmail.com"
            className="w-max font-display text-xl font-bold text-signal-soft transition-colors duration-300 hover:text-signal"
          >
            james.william.hou@gmail.com
          </a>
        </div>
      </main>

      <footer className="border-t border-line">
        <div className="mx-auto flex max-w-3xl items-center justify-between px-5 py-8 sm:px-8">
          <span className="text-[13px] text-ink-3">For iPhone, iOS 17 and up</span>
          <a href="/" className="text-[13px] text-ink-2 transition-colors duration-300 hover:text-ink">
            Lapse
          </a>
        </div>
      </footer>
    </div>
  );
}
