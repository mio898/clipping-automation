import {useMemo} from 'react';
import {AbsoluteFill, Sequence, interpolate, useCurrentFrame, useVideoConfig} from 'remotion';
import type {Caption} from '@remotion/captions';

// Stil seit 2026-12-13 (Mio, Schnitt-Learnings): 1–2 Wörter gleichzeitig, mittig, fett, GROSSBUCHSTABEN,
// dicker schwarzer Rand, Akzentfarbe wechselt je Einblendung (weiß / gelb / pink). Aktionen (*LACHT*) als eigene Einblendung.
const FARBEN = ['#FFFFFF', '#FFD400', '#FF3EA5'];
const MAX_WOERTER = 2;

type Token = {text: string; fromMs: number; toMs: number};
type Page = {startMs: number; endMs: number; tokens: Token[]; aktion: boolean};

const istAktion = (c: Caption) => /^\s*\*.*\*\s*$/.test(c.text);

const buildPages = (captions: Caption[], breaksMs: number[]): Page[] => {
  const pages: Page[] = [];
  let cur: Page | null = null;
  let words = 0;
  for (const c of [...captions].sort((a, b) => a.startMs - b.startMs)) {
    const aktion = istAktion(c);
    const isWord = /[\p{L}\p{N}]/u.test(c.text) && /^\s/.test(c.text);
    const crossesCut = cur && breaksMs.some((b) => cur!.startMs < b && c.startMs >= b);
    const gap = cur ? c.startMs - cur.endMs : 0;
    if (!cur || aktion || cur.aktion || crossesCut || (isWord && (gap > 250 || words >= MAX_WOERTER || c.startMs - cur.startMs > 900))) {
      cur = {startMs: c.startMs, endMs: c.endMs, tokens: [], aktion};
      pages.push(cur);
      words = 0;
    }
    cur.tokens.push({text: cur.tokens.length === 0 ? c.text.trimStart() : c.text, fromMs: c.startMs, toMs: c.endMs});
    cur.endMs = Math.max(cur.endMs, c.endMs);
    if (isWord) words++;
  }
  return pages;
};

const PageView: React.FC<{page: Page; top: number; farbe: string}> = ({page, top, farbe}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();
  // kurzer Pop beim Einblenden
  const s = interpolate(frame, [0, Math.round(0.08 * fps)], [0.82, 1], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'});
  return (
    <AbsoluteFill style={{top: top - 80, height: 160, alignItems: 'center', justifyContent: 'center'}}>
      <div style={{fontFamily: '"Arial Black", sans-serif', fontWeight: 900, fontSize: page.aktion ? 70 : 88, lineHeight: 1.05,
        textAlign: 'center', padding: '0 60px', color: farbe, WebkitTextStroke: '14px black', paintOrder: 'stroke fill',
        textTransform: 'uppercase', transform: `scale(${s})`, fontStyle: page.aktion ? 'italic' : 'normal'}}>
        {page.tokens.map((t) => t.text).join('')}
      </div>
    </AbsoluteFill>
  );
};

export const Captions: React.FC<{captions: Caption[]; top: number; breaksMs: number[]}> = ({captions, top, breaksMs}) => {
  const {fps} = useVideoConfig();
  // Aktionen (*LACHT*) laufen auf eigener Ebene etwas oberhalb, damit Wörter sie nicht verdrängen
  const aktionen = useMemo(() => captions.filter(istAktion), [captions]);
  const pages = useMemo(() => buildPages(captions.filter((c) => !istAktion(c)), breaksMs), [captions, breaksMs]);
  let n = 0;
  return (
    <>
      {aktionen.map((c, i) => (
        <Sequence key={`a${i}`} from={Math.round((c.startMs / 1000) * fps)}
          durationInFrames={Math.max(1, Math.round(((c.endMs - c.startMs) / 1000) * fps))} layout="none">
          <PageView page={{startMs: c.startMs, endMs: c.endMs, tokens: [{text: c.text.trim(), fromMs: c.startMs, toMs: c.endMs}], aktion: true}}
            top={top - 130} farbe="#FFD400" />
        </Sequence>
      ))}
      {pages.map((page, i) => {
        const next = pages[i + 1];
        const endMs = Math.min(next ? next.startMs : Infinity, page.endMs + (page.aktion ? 500 : 200));
        const farbe = page.aktion ? '#FFD400' : FARBEN[n++ % FARBEN.length];
        return (
          <Sequence key={i} from={Math.round((page.startMs / 1000) * fps)}
            durationInFrames={Math.max(1, Math.round(((endMs - page.startMs) / 1000) * fps))} layout="none">
            <PageView page={page} top={top} farbe={farbe} />
          </Sequence>
        );
      })}
    </>
  );
};
