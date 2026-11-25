// Schärft die Facecam per KI (Real-ESRGAN, Modell realesr-animevideov3 x4) und mischt 40 % Original
// zurück, damit das Gesicht natürlich bleibt. Ergebnis: arbeit/<id>/cam_up.mp4 (gleiche Zeitachse wie raw.mp4).
// Seit 2026-11-19 (Mio): erst schneiden, dann schärfen – nur Frames innerhalb der Spec-Segmente (+0,25 s) gehen durch die KI,
// alle anderen Frames kommen im Clip nie vor und werden nur als Platzhalter gefüllt.
// Aufruf: node tools/upscale-cam.mjs ../arbeit/<id>
import fs from 'node:fs'; import path from 'node:path'; import {execFileSync} from 'node:child_process';
const work = path.resolve(process.argv[2]);
const spec = JSON.parse(fs.readFileSync(path.join(work, 'spec.json'), 'utf8'));
const f = spec.facecam; if (!f) { console.log('keine Facecam – nichts zu tun'); process.exit(0); }
const R = path.resolve(process.env.HOME, 'Clipping/tools/realesrgan');
const raw = path.join(work, 'raw.mp4'), out = path.join(work, 'cam_up.mp4');
// Schärf-Faktor je Cam-Größe (2026-11-25): Ziel ≥ ~1080 px Breite. x4 bei großen Cams brauchte ~35 Min/Clip → lief ins Zeitlimit → unscharfer Ersatz.
const S = Math.max(2, Math.min(4, Math.ceil(1080 / f.w)));
const key = JSON.stringify({f, segs: spec.segments, S});
const keyFile = path.join(work, 'cam_up.key');
if (fs.existsSync(out) && fs.statSync(out).mtimeMs > fs.statSync(raw).mtimeMs && fs.existsSync(keyFile) && fs.readFileSync(keyFile, 'utf8') === key) { console.log('cam_up.mp4 aktuell'); process.exit(0); }

// Vorbereitete Facecam der Box (seit 2026-11-19 23:xx, Mio: Claude soll nur noch schneiden): cam_up_vorb.mp4 + facecam.json liegen schon in arbeit/<id>.
// 21.11.2026 (Mio: Box-Cam zu verpixelt): Box-Cam nur noch mit MIT_VORB=1 zuerst; Standard ist KI-Schärfung, Box-Cam ist Fallback vor CPU.
// Liegt spec.facecam im vorbereiteten Bereich (facecam.json -> vorb), wird nur zugeschnitten (kein Schärfen, keine KI). Sonst weiter wie bisher.
try {
  const vj = path.join(work, 'facecam.json'), vv = path.join(work, 'cam_up_vorb.mp4');
  if (process.env.MIT_VORB && fs.existsSync(vj) && fs.existsSync(vv)) {
    const v = JSON.parse(fs.readFileSync(vj, 'utf8')).vorb;
    if (f.x >= v.x && f.y >= v.y && f.x + f.w <= v.x + v.w && f.y + f.h <= v.y + v.h) {
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', vv, '-vf', `crop=${f.w*4}:${f.h*4}:${(f.x - v.x)*4}:${(f.y - v.y)*4},format=yuv420p`,
        '-an', '-c:v', 'libx264', '-preset', 'fast', '-crf', '12', out], {stdio: ['ignore', 'ignore', 'inherit']});
      fs.writeFileSync(keyFile, key); console.log('FERTIG (vorbereitet von der Box, nur zugeschnitten)', out); process.exit(0);
    }
    console.log('spec.facecam liegt nicht im vorbereiteten Bereich – schärfe selbst');
  }
} catch (e) { console.log('vorbereitete Cam nicht nutzbar (' + e.message + ') – schärfe selbst'); }
// Fallback ohne Grafikkarte (2026-11-19, Mio): wenn die KI nicht läuft (Deckel zu, GPU weg, Zeitlimit), CPU-Schärfung per ffmpeg
const cpuFallback = (why) => {
  try { const vj = path.join(work, 'facecam.json'), vv = path.join(work, 'cam_up_vorb.mp4');
    if (fs.existsSync(vj) && fs.existsSync(vv)) { const v = JSON.parse(fs.readFileSync(vj, 'utf8')).vorb;
      if (f.x >= v.x && f.y >= v.y && f.x + f.w <= v.x + v.w && f.y + f.h <= v.y + v.h) {
        execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', vv, '-vf', `crop=${f.w*4}:${f.h*4}:${(f.x - v.x)*4}:${(f.y - v.y)*4},format=yuv420p`, '-an', '-c:v', 'libx264', '-preset', 'fast', '-crf', '12', out], {stdio: ['ignore', 'ignore', 'inherit']});
        fs.writeFileSync(keyFile, key); console.log('KI nicht möglich (' + why + ') – nutze Box-Cam', out); fs.writeFileSync(path.join(work, 'cam_methode.txt'), 'Box-Cam-Ersatz: ' + why + '\n'); process.exit(0); } } } catch (e) {}
  console.log('KI-Schärfung nicht möglich (' + why + ') – nutze CPU-Schärfung (lanczos + unsharp)');
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', raw, '-vf', `crop=${f.w}:${f.h}:${f.x}:${f.y},scale=${f.w*4}:${f.h*4}:flags=lanczos,unsharp=5:5:1.0:5:5:0.0,format=yuv420p`,
    '-an', '-c:v', 'libx264', '-preset', 'fast', '-crf', '16', out], {stdio: ['ignore', 'ignore', 'inherit']});
  fs.writeFileSync(keyFile, key); console.log('FERTIG (CPU)', out); fs.writeFileSync(path.join(work, 'cam_methode.txt'), 'CPU-Ersatz: ' + why + '\n'); process.exit(0);
};
if (process.env.CAM_CPU) cpuFallback('CAM_CPU gesetzt');
const fin = path.join(work, 'cam_in'), fout = path.join(work, 'cam_out');
for (const d of [fin, fout]) { fs.rmSync(d, {recursive: true, force: true}); fs.mkdirSync(d); }
const W = f.w * S, H = f.h * S;
const run = (cmd, args) => execFileSync(cmd, args, {stdio: ['ignore', 'ignore', 'inherit']});
console.log('1/3 Facecam-Frames ausschneiden');
run('ffmpeg', ['-v', 'error', '-y', '-i', raw, '-vf', `crop=${f.w}:${f.h}:${f.x}:${f.y}`, '-fps_mode', 'passthrough', path.join(fin, '%06d.png')]);
const fpsStr = execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=r_frame_rate', '-of', 'csv=p=0', raw]).toString().trim();
const [fa, fb] = fpsStr.split('/').map(Number); const fpsNum = fb ? fa / fb : fa;
const all = fs.readdirSync(fin).filter((n) => n.endsWith('.png')).sort();
const needed = (n) => { const t = (parseInt(n, 10) - 1) / fpsNum; return spec.segments.some(([a, b]) => t >= a - 0.25 && t <= b + 0.25); };
const fskip = path.join(work, 'cam_skip'); fs.rmSync(fskip, {recursive: true, force: true}); fs.mkdirSync(fskip);
const skipped = all.filter((n) => !needed(n));
for (const n of skipped) fs.renameSync(path.join(fin, n), path.join(fskip, n));
console.log('2/3 KI-Hochskalierung x' + S, all.length - skipped.length, 'von', all.length, 'Frames (Rest wird weggeschnitten)');
try { execFileSync(path.join(R, 'realesrgan-ncnn-vulkan'), ['-i', fin, '-o', fout, '-n', 'realesr-animevideov3', '-s', String(S), '-m', path.join(R, 'models'), '-j', '2:2:2'], {stdio: ['ignore', 'ignore', 'inherit'], timeout: 45*60*1000}); if (fs.readdirSync(fout).filter((n) => n.endsWith('.png')).length < all.length - skipped.length) throw new Error('zu wenige Frames'); } catch (e) { for (const d of [fin, fout, fskip]) fs.rmSync(d, {recursive: true, force: true}); cpuFallback(e.message.split('\n')[0]); }
// Platzhalter für weggeschnittene Frames (werden im Clip nie gezeigt)
if (skipped.length) {
  const ph = path.join(work, 'cam_platzhalter.png');
  run('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', `color=c=black:s=${W}x${H}`, '-frames:v', '1', ph]);
  for (const n of skipped) fs.copyFileSync(ph, path.join(fout, n));
  fs.rmSync(ph, {force: true});
}
console.log('3/3 Video bauen + 40 % Original einmischen');
const fps = execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=r_frame_rate', '-of', 'csv=p=0', raw]).toString().trim();
run('ffmpeg', ['-v', 'error', '-y', '-framerate', fps, '-i', path.join(fout, '%06d.png'), '-i', raw,
  '-filter_complex', `[1:v]crop=${f.w}:${f.h}:${f.x}:${f.y},scale=${W}:${H}:flags=lanczos,format=yuv444p[o];[0:v]scale=${W}:${H},format=yuv444p[u];[o][u]blend=all_expr='A*0.4+B*0.6',format=yuv420p[v]`,
  '-map', '[v]', '-an', '-c:v', 'libx264', '-preset', 'slow', '-crf', '14', out]);
for (const d of [fin, fout, fskip]) fs.rmSync(d, {recursive: true, force: true});
fs.writeFileSync(keyFile, key);
console.log('FERTIG', out); fs.writeFileSync(path.join(work, 'cam_methode.txt'), 'KI x' + S + '\n');
