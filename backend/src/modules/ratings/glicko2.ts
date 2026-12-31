/**
 * Validated Glicko-2 rating system implementation (Mark E. Glickman, 2013).
 * Used strictly for online competitive ratings, isolated per time category.
 */

export interface Glicko2Rating {
  rating: number;
  rd: number;
  volatility: number;
  gamesPlayed: number;
  provisional: boolean;
  /** Optional known career peak; active category settlement maintains it. */
  peakRating?: number;
}

const SCALE = 173.7178;
const TAU = 0.5;
const EPSILON = 0.000001;

export function createInitialRating(rating = 1200): Glicko2Rating {
  return {
    rating,
    rd: 350,
    volatility: 0.06,
    gamesPlayed: 0,
    provisional: true,
  };
}

function g(phi: number): number {
  return 1 / Math.sqrt(1 + (3 * phi * phi) / (Math.PI * Math.PI));
}

function e(mu: number, muJ: number, phiJ: number): number {
  return 1 / (1 + Math.exp(-g(phiJ) * (mu - muJ)));
}

/**
 * Updates a player's Glicko-2 rating after a single rated match (score: 1=win, 0.5=draw, 0=loss).
 */
export function updateGlicko2(
  player: Glicko2Rating,
  opponent: Glicko2Rating,
  score: 0 | 0.5 | 1,
): Glicko2Rating {
  const mu = (player.rating - 1500) / SCALE;
  const phi = player.rd / SCALE;
  const sigma = player.volatility;

  const muJ = (opponent.rating - 1500) / SCALE;
  const phiJ = opponent.rd / SCALE;

  const gPhiJ = g(phiJ);
  const eVal = e(mu, muJ, phiJ);

  const v = 1 / (gPhiJ * gPhiJ * eVal * (1 - eVal));
  const delta = v * gPhiJ * (score - eVal);

  const a = Math.log(sigma * sigma);
  const f = (x: number) => {
    const ex = Math.exp(x);
    const num1 = ex * (delta * delta - phi * phi - v - ex);
    const den1 = 2 * Math.pow(phi * phi + v + ex, 2);
    return num1 / den1 - (x - a) / (TAU * TAU);
  };

  let A = a;
  let B: number;
  if (delta * delta > phi * phi + v) {
    B = Math.log(delta * delta - phi * phi - v);
  } else {
    let k = 1;
    while (f(a - k * TAU) < 0 && k < 100) {
      k++;
    }
    B = a - k * TAU;
  }

  let fA = f(A);
  let fB = f(B);
  let iter = 0;
  while (Math.abs(B - A) > EPSILON && iter < 100) {
    const C = A + ((A - B) * fA) / (fB - fA);
    const fC = f(C);
    if (fC * fB <= 0) {
      A = B;
      fA = fB;
    } else {
      fA /= 2;
    }
    B = C;
    fB = fC;
    iter++;
  }

  const sigmaPrime = Math.exp(A / 2);
  const phiStar = Math.sqrt(phi * phi + sigmaPrime * sigmaPrime);
  const phiPrime = 1 / Math.sqrt(1 / (phiStar * phiStar) + 1 / v);
  const muPrime = mu + phiPrime * phiPrime * gPhiJ * (score - eVal);

  const newRating = Math.max(100, Math.round((SCALE * muPrime + 1500) * 100) / 100);
  const newRd = Math.max(30, Math.min(350, Math.round(SCALE * phiPrime * 100) / 100));
  const gamesPlayed = player.gamesPlayed + 1;

  return {
    rating: newRating,
    rd: newRd,
    volatility: Math.round(sigmaPrime * 100000) / 100000,
    gamesPlayed,
    provisional: gamesPlayed < 10 || newRd > 110,
  };
}
