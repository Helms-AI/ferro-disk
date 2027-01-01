import './fonts';
import './tokens.css';
import './base.css';
import './site.css';
import { startBeats } from './beats';
import { startCopy } from './copy';
import { startMotion } from './motion';
import { startTour } from './tour';
import { startTrial } from './trial';
import { startWall } from './wall';

startMotion();
startBeats();
startWall();
startTour();
startTrial();
startCopy();
