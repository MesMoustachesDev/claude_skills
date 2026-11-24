// Les briques communes des pubs : temps en secondes, courbes, titres, plans filmés, fond continu.
import React, { useLayoutEffect, useState } from 'react';
import { Easing, Freeze, Img, OffthreadVideo, Sequence, interpolate, staticFile } from 'remotion';

export const FPS = 30;
/** secondes → images */
export const f = (s: number) => Math.round(s * FPS);
export const lerp = (a: number, b: number, x: number) => a + (b - a) * x;
export const outCubic = Easing.out(Easing.cubic);
export const outBack = Easing.out(Easing.back(1.70158));
export const inOut = Easing.inOut(Easing.cubic);
/** 0 → 1 entre a et b (secondes), borné, avec une courbe */
export const seg = (t: number, a: number, b: number, ease: (x: number) => number = (x) => x) =>
  interpolate(t, [a, b], [0, 1], { extrapolateLeft: 'clamp', extrapolateRight: 'clamp', easing: ease });

/** apparition « pop » : grossi puis ramené à 1 avec un rebond */
export const pop = (t: number, at: number, dur = 0.28, from = 1.35): React.CSSProperties => {
  const p = seg(t, at, at + dur);
  return { opacity: p > 0 ? 1 : 0, transform: `scale(${lerp(from, 1, outBack(p))})` };
};
/** glissement d'entrée */
export const slideIn = (t: number, at: number, dur = 0.3, dx = 0, dy = 40): React.CSSProperties => {
  const p = seg(t, at, at + dur, outCubic);
  return { opacity: p, transform: `translate(${dx * (1 - p)}px, ${dy * (1 - p)}px)` };
};

/**
 * Un titre de plan, visible de a à b : chaque ligne « pop » à son temps, la dernière est surlignée
 * (couleur d'accent qui se déroule). Par défaut : lignes à a+.05 et a+.4, surlignage de a+.5 à a+.85.
 */
export const Caption: React.FC<{
  t: number; a: number; b: number; lines: string[];
  at?: number[]; hl?: [number, number]; style?: React.CSSProperties;
}> = ({ t, a, b, lines, at, hl, style }) => {
  if (t < a || t >= b) return null;
  const times = at ?? lines.map((_, i) => a + 0.05 + i * 0.35);
  const [h0, h1] = hl ?? [times[times.length - 1] + 0.1, times[times.length - 1] + 0.45];
  return (
    <div className="headline" style={style}>
      {lines.map((l, i) => (
        <span key={i} className="line" style={pop(t, times[i])}>
          {i === lines.length - 1
            ? <span className="hl" style={{ ['--w' as string]: seg(t, h0, h1, outCubic) }}><span>{l}</span></span>
            : l}
        </span>
      ))}
    </div>
  );
};

/**
 * Un plan filmé : de `from` à `to` (secondes de la pub), la vidéo part de `startAt` s et avance à `rate`.
 * Plus courte que son créneau, elle reste figée sur sa dernière image (`clipDur` : sa durée, `clips.sh dur`).
 * Attention : <OffthreadVideo> rend une <img>, pas une <video> : place-le par `style`, pas par une règle CSS `video`.
 */
export const Plan: React.FC<{
  src: string; from: number; to: number; startAt?: number; rate?: number; clipDur: number; style?: React.CSSProperties;
}> = ({ src, from, to, startAt = 0, rate = 1, clipDur, style }) => {
  const last = Math.floor(((clipDur - 0.04 - startAt) / rate) * FPS);
  // un seul <Sequence> pour tout le plan : <Freeze> compte ses images depuis le début de sa séquence
  return (
    <Sequence from={f(from)} durationInFrames={f(to - from)} layout="none">
      <Freeze frame={last} active={(fr) => fr >= last}>
        <OffthreadVideo src={staticFile(src)} muted trimBefore={f(startAt)} playbackRate={rate} style={style} />
      </Freeze>
    </Sequence>
  );
};

/**
 * Le fond qui ne coupe pas : l'accroche (vidéo ou image) continue derrière la scène, floutée et assombrie.
 * La vidéo est à `start` s quand la pub est à `from` s, puis avance à `rate`. À mettre en premier enfant de la scène.
 */
export type Bg = { src: string; from: number; to: number; start?: number; rate?: number; clipDur?: number };
export const Background: React.FC<{ bg?: Bg }> = ({ bg }) => {
  if (!bg) return null;
  const style: React.CSSProperties = { position: 'absolute', left: -60, top: -60, width: 1200, height: 2040, objectFit: 'cover',
    filter: 'blur(10px) brightness(.5) saturate(1.1)', zIndex: 0, pointerEvents: 'none' };
  if (/\.(jpe?g|png)$/i.test(bg.src)) return <Img src={staticFile(bg.src)} style={style} />;
  return <Plan src={bg.src} from={bg.from} to={bg.to} startAt={bg.start ?? 0} rate={bg.rate ?? 1} clipDur={bg.clipDur ?? 999} style={style} />;
};

/** centre d'un élément dans `root` (positions de mise en page, sans les transformations) : pour viser un doigt */
export function useCenter(el: React.RefObject<HTMLElement | null>, root: React.RefObject<HTMLElement | null>) {
  const [p, setP] = useState({ x: 0, y: 0 });
  useLayoutEffect(() => {
    let e: HTMLElement | null = el.current, x = 0, y = 0;
    if (!e) return;
    const w = e.offsetWidth, h = e.offsetHeight;
    while (e && e !== root.current) { x += e.offsetLeft; y += e.offsetTop; e = e.offsetParent as HTMLElement | null; }
    if (x + w / 2 !== p.x || y + h / 2 !== p.y) setP({ x: x + w / 2, y: y + h / 2 });
  });
  return p;
}
