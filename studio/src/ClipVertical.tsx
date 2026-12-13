import {AbsoluteFill, Audio, Sequence, interpolate, staticFile, useCurrentFrame, useVideoConfig} from 'remotion';
import {CropView} from './CropView';
import {Title} from './Title';
import {Labels} from './Labels';
import {Captions} from './Captions';
import {Intro} from './Intro';
import type {ClipProps, Punch, Shake, Dumpf, Traurig, Box} from './types';

const W = 1080;
const H = 1920;

const GRADES = {
  wasted: 'sepia(0.55) saturate(1.6) hue-rotate(-12deg) contrast(1.15) brightness(1.05)',
  hype: 'saturate(1.5) contrast(1.12)',
  none: undefined,
};

const punchZoom = (punches: Punch[], target: Punch['target'], t: number) =>
  punches.filter((p) => p.target === target).reduce((z, p) => {
    const rampIn = Math.min(p.ramp ?? 0.12, Math.max(0.05, p.toSeconds - p.fromSeconds - 0.12)); // lange ramp = langsamer Spannungs-Zoom
    const k = interpolate(t, [p.fromSeconds, p.fromSeconds + rampIn, p.toSeconds - 0.12, p.toSeconds], [0, 1, 1, 0],
      {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'});
    return z * (1 + (p.scale - 1) * k);
  }, 1);

const clamp = {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'} as const;
// Shake: kurzes, abklingendes Wackeln (Pointe/Schrei)
const shakeOffset = (shakes: Shake[], t: number) => shakes.reduce((o, s) => {
  if (t < s.atSeconds || t > s.atSeconds + s.durationSeconds) return o;
  const k = 1 - (t - s.atSeconds) / s.durationSeconds;
  return {x: o.x + Math.sin(t * 97) * s.strength * k, y: o.y + Math.cos(t * 83) * s.strength * k};
}, {x: 0, y: 0});
// Ein-/Ausblend-Faktor 0..1 für einen Zeitbereich (weiche Kanten)
const bereich = (t: number, a: number, b: number, fade = 0.15) => interpolate(t, [a - fade, a, b, b + fade], [0, 1, 1, 0], clamp);
const dumpfWerte = (dumpf: Dumpf[], traurig: Traurig[], t: number) => {
  let mix = 0, vol = 1;
  for (const d of dumpf) { const k = bereich(t, d.fromSeconds, d.toSeconds, 0.12); mix = Math.max(mix, d.mix * k); vol *= 1 - (1 - d.volume) * k; }
  for (const d of traurig) { const k = bereich(t, d.fromSeconds, d.toSeconds, 0.3); mix = Math.max(mix, k); vol *= 1 - 0.8 * k; } // ~800 Hz Tiefpass, ~20 % Lautstärke
  return {mix, vol};
};

export const ClipVertical: React.FC<ClipProps> = (p) => {
  const frame = useCurrentFrame();
  const {fps, durationInFrames} = useVideoConfig();
  const t = frame / fps;

  const faceH = p.facecam ? Math.round(H * p.facecamShare) : 0;
  const gameH = H - faceH;
  const faceZoom = punchZoom(p.punches, 'face', t);
  const gameZoom = punchZoom(p.punches, 'game', t);
  const grade = [...p.grades].reverse().find((g) => t >= g.fromSeconds);
  // Traurig-Moment (2026-12-13): Schwarz-Weiß, dunkler, Vignette, langsamer Zoom 100→115 %
  const traurig = p.traurig ?? [];
  const tr = traurig.find((x) => t >= x.fromSeconds - 0.3 && t <= x.toSeconds + 0.3);
  const trK = tr ? bereich(t, tr.fromSeconds, tr.toSeconds, 0.3) : 0;
  const trZoom = tr ? 1 + 0.15 * interpolate(t, [tr.fromSeconds, tr.toSeconds], [0, 1], clamp) * trK : 1;
  const filter = [grade ? GRADES[grade.style] : undefined, trK > 0.01 ? `grayscale(${trK}) brightness(${1 - 0.15 * trK})` : undefined].filter(Boolean).join(' ') || undefined;
  const shake = shakeOffset(p.shakes ?? [], t);
  // Cam folgt dem Sprecher (2026-12-13): Ausschnitt innerhalb der Facecam je Zeitbereich
  const fokus = (p.camFokus ?? []).find((c) => t >= c.fromSeconds && t < c.toSeconds);
  const camBox = (): Box => {
    const fc = p.facecam!;
    if (!p.facecamVideo) return fokus ? fokus.box : fc;
    const sx = p.facecamVideo.width / fc.w, sy = p.facecamVideo.height / fc.h;
    return fokus ? {x: (fokus.box.x - fc.x) * sx, y: (fokus.box.y - fc.y) * sy, w: fokus.box.w * sx, h: fokus.box.h * sy}
      : {x: 0, y: 0, w: p.facecamVideo.width, h: p.facecamVideo.height};
  };
  const dumpfAt = (f: number) => dumpfWerte(p.dumpf ?? [], traurig, f / fps);
  // Variante A: Blur + leiserer Originalton, solange der Hook gesprochen wird
  const introEnd = p.intro ? p.intro.durationSeconds : 0;
  const blur = p.intro ? interpolate(t, [0, introEnd - 0.25, introEnd], [22, 22, 0], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'}) : 0;
  const gameVolume = (f: number) => (p.intro ? interpolate(f / fps, [0, introEnd - 0.3, introEnd], [0.18, 0.18, 1], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'}) : 1);

  // Segmente hintereinander legen (Jump-Cuts)
  let cursor = 0;
  const parts = p.segments.map((s) => {
    const len = Math.round((s.toSeconds - s.fromSeconds) * fps);
    const part = {from: cursor, len, startFrom: Math.round(s.fromSeconds * fps)};
    cursor += len;
    return part;
  });

  return (
    <AbsoluteFill style={{backgroundColor: 'black'}}>
      <AbsoluteFill style={{filter: blur > 0.1 ? `blur(${blur}px) brightness(${1 - blur / 80})` : undefined,
        transform: `translate(${shake.x}px, ${shake.y}px) scale(${(blur > 0.1 ? 1.06 : 1) * trZoom * (shake.x || shake.y ? 1.03 : 1)})`}}>
      {parts.map((part, i) => (
        <Sequence key={i} from={part.from} durationInFrames={part.len} layout="none">
          {p.facecam && p.facecamTri && (
            <div style={{position: 'absolute', top: 0, left: 0, width: W, height: faceH, overflow: 'hidden'}}>
              <CropView video={p.video} box={p.facecamTri.bgBox} sourceWidth={p.sourceWidth} sourceHeight={p.sourceHeight}
                width={W} height={faceH} muted startFrom={part.startFrom} filter={filter} />
              <div style={{position: 'absolute', inset: 0, clipPath: 'polygon(50% 0%, 100% 100%, 0% 100%)',
                transform: `scale(${faceZoom})`, transformOrigin: '50% 100%'}}>
                <CropView video={p.facecamTri.src} box={{x: 0, y: 0, w: 1080, h: 960}} sourceWidth={1080} sourceHeight={960}
                  width={W} height={faceH} muted startFrom={part.startFrom} filter={filter} />
              </div>
            </div>
          )}
          {p.facecam && !p.facecamTri && (
            <div style={{position: 'absolute', top: 0, left: 0}}>
              <CropView
                video={p.facecamVideo ? p.facecamVideo.src : p.video}
                box={camBox()}
                sourceWidth={p.facecamVideo ? p.facecamVideo.width : p.sourceWidth}
                sourceHeight={p.facecamVideo ? p.facecamVideo.height : p.sourceHeight}
                width={W} height={faceH} zoom={faceZoom} muted startFrom={part.startFrom} filter={filter} />
            </div>
          )}
          {gameH > 0 ? (
          <div style={{position: 'absolute', top: faceH, left: 0}}>
            <CropView video={p.video} box={p.gameplay} sourceWidth={p.sourceWidth} sourceHeight={p.sourceHeight}
              width={W} height={gameH} zoom={gameZoom} startFrom={part.startFrom} filter={filter}
              volume={(f: number) => { const d = dumpfAt(f + part.from); return gameVolume(f + part.from) * (1 - d.mix) * d.vol; }} />
          </div>
          ) : (
            // layout cam_voll (2026-11-25): kein Screen-Bild, nur der Originalton
            <Audio src={staticFile(p.video)} startFrom={part.startFrom}
              volume={(f: number) => { const d = dumpfAt(f + part.from); return gameVolume(f + part.from) * (1 - d.mix) * d.vol; }} />
          )}
          {p.dumpfAudio && (
            // Tiefpass-Ton (dumpf), nur dort hörbar, wo dumpf/traurig gesetzt ist
            <Audio src={staticFile(p.dumpfAudio)} startFrom={part.startFrom}
              volume={(f: number) => { const d = dumpfAt(f + part.from); return gameVolume(f + part.from) * d.mix * d.vol; }} />
          )}
        </Sequence>
      ))}
      </AbsoluteFill>

      {p.flashes.map((f, i) => {
        const a = Math.round(f.atSeconds * fps);
        const d = Math.max(2, Math.round(f.durationSeconds * fps));
        const o = interpolate(frame, [a, a + 1, a + d], [0, 0.55, 0], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'});
        return <AbsoluteFill key={i} style={{backgroundColor: f.color, opacity: o, mixBlendMode: 'screen'}} />;
      })}

      {trK > 0.01 && (
        <AbsoluteFill style={{background: 'radial-gradient(ellipse at center, rgba(0,0,0,0) 45%, rgba(0,0,0,0.75) 100%)', opacity: trK}} />
      )}
      {p.traurigMusik && traurig.map((x, i) => {
        const a = Math.round(x.fromSeconds * fps), len = Math.max(1, Math.round((x.toSeconds - x.fromSeconds + 0.6) * fps));
        return (
          <Sequence key={`tm${i}`} from={a} durationInFrames={len} layout="none">
            <Audio src={staticFile(p.traurigMusik!)} volume={(f: number) => 0.55 * interpolate(f, [0, Math.round(0.4 * fps), len - Math.round(0.6 * fps), len], [0, 1, 1, 0], clamp)} />
          </Sequence>
        );
      })}
      {p.facecamTri?.tag && (
        <div style={{position: 'absolute', top: 40, width: '100%', textAlign: 'center', fontFamily: '"Arial Rounded MT Bold", "Arial", sans-serif',
          fontSize: 64, color: 'white', letterSpacing: 2, textShadow: '0 3px 10px rgba(0,0,0,0.8)'}}>{p.facecamTri.tag}</div>
      )}
      {p.title && <Title text={p.title} top={150} untilSeconds={p.titleSeconds ?? null} />}
      {p.intro && <Intro text={p.intro.text} durationSeconds={p.intro.durationSeconds} audio={p.intro.audio} volume={p.intro.volume ?? 1} />}
      {/* Labels seit 2026-12-13 etwas unter der Naht, damit sie nicht mit den mittigen Untertiteln kollidieren */}
      <Labels labels={p.labels} top={p.facecam && faceH < H ? faceH + 190 : H * 0.42} />
      {/* Untertitel mittig (2026-12-13): im Split auf der Naht zwischen Cam und Gameplay, sonst leicht unter der Mitte */}
      {p.captions.length > 0 && <Captions captions={p.captions} top={p.facecam && faceH < H ? faceH : Math.round(H * 0.62)} breaksMs={parts.slice(1).map((x) => Math.round((x.from / fps) * 1000))} />}

      {p.cta && (
        <Sequence from={durationInFrames - Math.round(2.2 * fps)} layout="none">
          <AbsoluteFill style={{justifyContent: 'flex-end', alignItems: 'center', paddingBottom: 90}}>
            <div style={{background: '#FF0033', color: 'white', borderRadius: 20, padding: '16px 32px',
              fontFamily: '"Arial Black", sans-serif', fontWeight: 900, fontSize: 48}}>▶ {p.cta}</div>
          </AbsoluteFill>
        </Sequence>
      )}

      {p.sfx.map((s, i) => (
        <Sequence key={i} from={Math.round(s.atSeconds * fps)} layout="none">
          <Audio src={staticFile(s.file)} volume={s.volume} />
        </Sequence>
      ))}
    </AbsoluteFill>
  );
};
