// La pub type, à copier puis adapter : accroche (galerie de captures, recherche « Aucun résultat »),
// scène téléphone (écran DESSINÉ : vidéo d'une autre app, Partager, feuille « Partager vers… », tap sur
// l'icône, écran de lancement ; puis les VRAIES vidéos de l'app), et fin (logo, promesse, lien en bio).
// Tout dépend de t (secondes) : jamais d'animation CSS ni de lecture vidéo libre.
// Fichiers dans public/ : icon.png, contenu.jpg (image fixe tirée de l'app), clips/*.mp4.
import React, { useRef } from 'react';
import { AbsoluteFill, Img, staticFile, useCurrentFrame, useVideoConfig } from 'remotion';
import { Background, Bg, Caption, Plan, inOut, lerp, outBack, outCubic, pop, seg, slideIn, useCenter } from './lib';
import './style.css';

export type PubProps = { bg?: Bg };
export const DURATION = 20;

const APP = 'MonApp';                       // nom affiché : depuis la config projet
const QUERY = 'pâte à crêpes';

// Calendrier de la partie téléphone (secondes)
const T = {
  phoneIn: 4.7,
  shareTap: 6.0,      // tap sur « Partager » dans l'autre app
  sheetUp: 6.25,      // la feuille de partage monte
  fingerGo: 6.9,      // le doigt va vers l'icône de l'app
  appTap: 7.55,       // tap sur l'icône
  splash: 7.95,       // l'app s'ouvre
  real: 8.7,          // vraies vidéos de l'app
  end: 17.2,
};
// Les vraies vidéos : fichier dans public/, créneau [a, b), vitesse, durée du clip (clips.sh dur), titre
const SHOTS = [
  { src: 'clips/c2-extract.mp4', a: 8.7, b: 13.0, rate: 1.15, dur: 4.87, lines: ['Ingrédients et étapes', 'détectés tout seuls.'] },
  { src: 'clips/c3-saved.mp4', a: 13.0, b: 15.0, rate: 1.0, dur: 2.4, lines: ['Rangée direct', 'dans ton carnet.'] },
  { src: 'clips/c4-steps.mp4', a: 15.0, b: 17.2, rate: 2.1, dur: 4.37, lines: ['Et tu cuisines', 'étape par étape.'] },
];
const CLIP: React.CSSProperties = { position: 'absolute', left: 0, top: 0, width: 568, height: 1235, objectFit: 'cover' };

const TILES: [string, string, string][] = [
  ['🍝', '#E9A15B', '#8E3A22'], ['🥗', '#9BD27A', '#2F6B3A'], ['🍰', '#F6C9D6', '#A5486A'],
  ['🍜', '#F2C77B', '#9A4B1E'], ['🥘', '#E88E5A', '#6E2A1A'], ['🍕', '#F5B26B', '#A23B22'],
  ['🥞', '#F3D59A', '#9B6324'], ['🌮', '#F2C46B', '#7A3E1B'], ['🍲', '#E59A6F', '#6A2C22'],
  ['🧁', '#F4C3D9', '#9E4A73'], ['🥐', '#F1CF8E', '#94581F'], ['🍛', '#EBB052', '#7C3E14'],
  ['🍣', '#F2B3A0', '#8F3B32'], ['🥧', '#EFC08A', '#8A4A20'], ['🍪', '#E8C08B', '#7D4A22'],
  ['🥙', '#E9B97A', '#7A4119'], ['🍤', '#F3B27E', '#9C4426'], ['🍮', '#F5D38A', '#9A5A1E'],
];

// ---------- 0 à 4,7 s : le chaos des captures ----------
const Hook: React.FC<{ t: number }> = ({ t }) => {
  const fast = Math.pow(seg(t, 2.4, 3.3), 1.6) * 1300;
  const s2 = t >= 2.4;
  const sp = outBack(seg(t, 2.45, 2.75));
  const n = Math.floor(seg(t, 2.8, 3.55) * QUERY.length);
  const nr = seg(t, 3.7, 3.95);
  const shake = t > 3.95 && t < 4.25 ? Math.sin((t - 3.95) * 70) * 14 * (1 - seg(t, 3.95, 4.25)) : 0;
  return (
    <div className="scene">
      <div className="gallery" style={{ transform: `translateY(${-120 - t * 60 - fast}px) rotate(-4deg)` }}>
        {Array.from({ length: 30 }, (_, i) => {
          const [em, c1, c2] = TILES[i % TILES.length];
          return (
            <div key={i} className="shot" style={{ background: `linear-gradient(160deg, ${c1}, ${c2})` }}>
              <div className="em">{em}</div>
              <div className="ui"><i /><i /><i /></div>
              <div className="bar" style={{ bottom: 70, width: 160 + (i * 37) % 120 }} />
              <div className="bar" style={{ bottom: 36, width: 110 + (i * 53) % 140, opacity: 0.6 }} />
            </div>
          );
        })}
      </div>
      <div className="abs" style={{ inset: 0, background: '#000', opacity: lerp(0.62, 0.55, seg(t, 2.4, 2.8)) }} />
      {t < 2.4 && (
        <div style={{ position: 'absolute', inset: 0, transform: `scale(${lerp(1, 1.06, seg(t, 1.5, 2.4))})` }}>
          <Caption t={t} a={0} b={2.4} lines={['Tes recettes TikTok', 'finissent en', "captures d'écran ?"]}
            at={[0.05, 0.55, 1.0]} hl={[1.15, 1.45]} style={{ top: 640, fontSize: 100, left: 50, right: 170 }} />
        </div>
      )}
      {s2 && (
        <>
          <div className="search" style={{ transform: `translateY(${(1 - sp) * -80}px) scale(${lerp(0.9, 1, sp)})` }}>
            <svg width="56" height="56" viewBox="0 0 24 24" fill="none" stroke="#888" strokeWidth="2.6" strokeLinecap="round"><circle cx="10.5" cy="10.5" r="6.5" /><path d="M15.5 15.5 21 21" /></svg>
            <span className={n ? '' : 'ph'}>{n ? QUERY.slice(0, n) : 'Rechercher'}</span>
            <span className="caret" style={{ opacity: Math.floor(t * 4) % 2 === 0 || (t > 2.8 && t < 3.55) ? 1 : 0 }} />
          </div>
          <div className="noresult" style={{ opacity: nr > 0 ? 1 : 0,
            transform: `scale(${lerp(0.7, 1, outBack(nr))}) rotate(${lerp(-6, -2, nr)}deg) translateX(${shake}px)` }}>
            <b>Aucun résultat</b><small>Elle était où, déjà ? 🙃</small>
          </div>
          <Caption t={t} a={2.4} b={4.7} lines={['Et au moment', 'de cuisiner…', 'introuvable.']}
            at={[2.5, 2.85, 3.9]} hl={[4.0, 4.3]} style={{ top: 1080, fontSize: 96, left: 50, right: 170 }} />
        </>
      )}
    </div>
  );
};

// ---------- 4,7 à 17,2 s : partager depuis l'autre app, puis la vraie app ----------
const PhoneScene: React.FC<{ t: number; bg?: Bg }> = ({ t, bg }) => {
  const screen = useRef<HTMLDivElement>(null), share = useRef<HTMLElement>(null), appIc = useRef<HTMLDivElement>(null);
  const pShare = useCenter(share, screen), pApp = useCenter(appIc, screen);
  const pin = seg(t, T.phoneIn, T.phoneIn + 0.45, outCubic);
  const z = seg(t, 9, T.end, inOut);
  const sh = seg(t, T.sheetUp, T.sheetUp + 0.35, outCubic);

  // doigt : tap sur Partager, puis sur l'icône de l'app
  let finger: React.CSSProperties = { opacity: 0 };
  if (t >= T.shareTap - 0.5 && t < T.sheetUp) {
    const p = seg(t, T.shareTap - 0.5, T.shareTap - 0.05, inOut);
    finger = { opacity: 1, left: lerp(330, pShare.x, p), top: lerp(1150, pShare.y, p),
      transform: `scale(${t > T.shareTap - 0.05 && t < T.shareTap + 0.15 ? 0.82 : 1})` };
  } else if (t >= T.fingerGo && t < T.splash) {
    const p = seg(t, T.fingerGo, T.appTap - 0.05, inOut);
    finger = { opacity: 1, left: lerp(pShare.x - 60, pApp.x, p), top: lerp(pShare.y + 200, pApp.y, p),
      transform: `scale(${t > T.appTap - 0.05 && t < T.appTap + 0.2 ? 0.82 : 1})` };
  }
  const rp = seg(t, T.appTap, T.appTap + 0.45);
  const spl = seg(t, T.splash, T.splash + 0.25);
  const capStyle = { top: 150, fontSize: 80 };

  return (
    <div className="scene" style={{ background: 'radial-gradient(120% 80% at 50% 30%, #3a1d29 0%, #160d12 70%)' }}>
      <Background bg={bg} />
      <Caption t={t} a={T.phoneIn} b={T.real} lines={['Sur TikTok :', `Partager → ${APP}`]}
        at={[T.phoneIn + 0.1, T.phoneIn + 0.45]} hl={[T.phoneIn + 0.55, T.phoneIn + 0.9]} style={capStyle} />
      {SHOTS.map((s) => (
        <Caption key={s.src} t={t} a={s.a} b={s.b} lines={s.lines} at={[s.a + 0.05, s.a + 0.35]} hl={[s.a + 0.45, s.a + 0.75]} style={capStyle} />
      ))}
      <div className="phone" style={{ zIndex: 1, transform: `translateY(${(1 - pin) * 700}px) rotate(${(1 - pin) * 8}deg) scale(${lerp(1, 1.04, z)})` }}>
        <div className="screen" ref={screen}>
          {/* écran dessiné : la vidéo de l'autre app et la feuille de partage */}
          <div className="drawn" style={{ opacity: t < T.real ? 1 : 0 }}>
            <div className="status" style={{ color: '#fff' }}><span className="time">09:41</span><span className="island" /></div>
            <div className="tt">
              <div className="photo" style={{ transform: `scale(${1 + seg(t, T.phoneIn, T.appTap) * 0.08}) translateX(${Math.sin(t * 1.3) * 8}px)` }}>
                <Img src={staticFile('contenu.jpg')} />
              </div>
              <div className="shade" />
              <div className="tabs">Abonnements <b>Pour toi</b></div>
              <div className="rail">
                <div className="b"><i><svg viewBox="0 0 24 24" fill="#fff"><path d="M12 21s-7.5-4.6-9.6-9.2C.9 8.6 3 5 6.5 5c2 0 3.6 1.1 5.5 3 1.9-1.9 3.5-3 5.5-3C21 5 23.1 8.6 21.6 11.8 19.5 16.4 12 21 12 21z" /></svg></i>48,2 k</div>
                <div className="b"><i><svg viewBox="0 0 24 24" fill="#fff"><path d="M12 3C6.5 3 2 6.8 2 11.5c0 2.6 1.4 4.9 3.6 6.5L5 21l3.6-1.9c1.1.3 2.2.4 3.4.4 5.5 0 10-3.8 10-8.5S17.5 3 12 3z" /></svg></i>1 204</div>
                <div className="b"><i><svg viewBox="0 0 24 24" fill="#fff"><path d="M6 3h12v18l-6-4-6 4z" /></svg></i>9 870</div>
                <div className="b share"><i ref={share}><svg viewBox="0 0 24 24" fill="#fff"><path d="M13 4v4C6 9 3 13.5 2.5 20c2.2-3.4 5.4-5.1 10.5-5.1V19l8.5-7.5z" /></svg></i>Partager</div>
              </div>
              <div className="cap"><b>@ta.recette.preferee</b>La meilleure pâte à crêpes, enfin 🤤 #crepes #recette</div>
            </div>
            <div className="sheet" style={{ transform: `translateY(${(1 - sh) * 560}px)` }}>
              <h4>Partager vers…</h4>
              <div className="apps">
                <div className="app"><div className="ic" style={{ background: '#34C759' }}>💬</div>Messages</div>
                <div className="app"><div className="ic" style={{ background: '#25D366' }}>📞</div>WhatsApp</div>
                <div className="app" style={{ transform: `scale(${t > T.appTap - 0.05 && t < T.appTap + 0.2 ? 0.9 : 1})` }}>
                  <div className="ic" ref={appIc}><Img src={staticFile('icon.png')} /></div>{APP}
                  <div className="ripple" style={{ opacity: rp > 0 && rp < 1 ? 1 - rp : 0, transform: `scale(${1 + rp * 0.6})` }} />
                </div>
                <div className="app"><div className="ic" style={{ background: '#E5E5EA', color: '#555' }}>⋯</div>Plus</div>
              </div>
            </div>
            <div className="splash" style={{ opacity: spl }}>
              <Img src={staticFile('icon.png')} style={{ transform: `scale(${lerp(0.6, 1, outBack(spl))})` }} />
            </div>
          </div>
          {/* les vraies vidéos de l'app */}
          {SHOTS.map((s) => <Plan key={s.src} src={s.src} from={s.a} to={s.b} rate={s.rate} clipDur={s.dur} style={CLIP} />)}
          <div className="finger" style={finger} />
        </div>
      </div>
    </div>
  );
};

// ---------- 17,2 à 20 s : fin ----------
const End: React.FC<{ t: number }> = ({ t }) => {
  const a = T.end, l = seg(t, a, a + 0.45);
  const fr = seg(t, a + 1.0, a + 1.3, outCubic);
  const b = seg(t, a + 1.3, a + 1.6);
  const pulse = t > a + 1.6 ? 1 + Math.sin((t - a - 1.6) * 7) * 0.035 : 1;
  return (
    <div className="scene end">
      <div className="logo" style={{ opacity: l > 0 ? 1 : 0, transform: `scale(${lerp(0.3, 1, outBack(l))}) rotate(${lerp(-14, 0, outCubic(l))}deg)` }}>
        <Img src={staticFile('icon.png')} />
      </div>
      <div className="brand" style={pop(t, a + 0.3, 0.3, 1.25)}>{APP}</div>
      <div className="tag" style={slideIn(t, a + 0.65, 0.35, 0, 40)}>Toutes tes recettes au même endroit, sur iPhone et Android.</div>
      <div className="pill free" style={{ opacity: fr, transform: `translateX(-50%) translateY(${(1 - fr) * 30}px)` }}>Gratuit pour commencer</div>
      <div className="pill bio" style={{ opacity: b > 0 ? 1 : 0, transform: `translateX(-50%) scale(${lerp(0.5, 1, outBack(b)) * pulse})` }}>Lien en bio ↓</div>
    </div>
  );
};

export const Pub: React.FC<PubProps> = ({ bg }) => {
  const t = useCurrentFrame() / useVideoConfig().fps;
  return (
    <AbsoluteFill style={{ background: 'var(--night)', overflow: 'hidden' }}>
      {t < T.phoneIn && <Hook t={t} />}
      {/* une scène qui porte des vidéos reste montée (masquée) : Remotion prépare ses images à l'avance */}
      <div style={{ display: t >= T.phoneIn && t < T.end ? 'block' : 'none' }}><PhoneScene t={t} bg={bg} /></div>
      {t >= T.end && <End t={t} />}
    </AbsoluteFill>
  );
};
