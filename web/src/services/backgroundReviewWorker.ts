import { apiRequest } from './api';
import { executePendingAnalysisJob } from './reviewSync';

let workerRunning = false;

/**
 * Silent opportunistic background reviewer (runs strictly when signed in and NOT in an active game).
 * Claims durable pending baseline jobs (Stockfish 18 Lite d10, MultiPV 1) and saves them
 * permanently to PostgreSQL — zero "Process Now" clicks required from the user!
 */
export async function runSilentBackgroundReviewPass(opts: { isInActiveGame: boolean }): Promise<boolean> {
  if (workerRunning || opts.isInActiveGame) return false;
  workerRunning = true;
  try {
    const data = await apiRequest<{ jobs?: any[] }>('/api/v1/reviews/jobs/pending?limit=1');
    const job = data?.jobs?.[0];
    if (!job || opts.isInActiveGame) return false;
    const res = await executePendingAnalysisJob(job);
    return res.ok;
  } catch {
    return false;
  } finally {
    workerRunning = false;
  }
}
