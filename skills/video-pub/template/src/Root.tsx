import { Composition } from 'remotion';
import { DURATION, Pub, PubProps } from './Pub';
import { FPS } from './lib';

// Une variante = un jeu de props : `render.sh . sortie.mp4 --props '{"bg":{...}}'`,
// ou une <Composition> de plus ici avec ses defaultProps.
const defaultProps: PubProps = {};

export const Root = () => (
  <Composition id="Pub" component={Pub} durationInFrames={Math.round(DURATION * FPS)} fps={FPS}
    width={1080} height={1920} defaultProps={defaultProps} />
);
