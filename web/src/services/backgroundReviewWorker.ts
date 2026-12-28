import { apiRequest } from './api';
import { executePendingAnalysisJob, hasForegroundReview } from './reviewSync';

let workerRunning = false;

/** Drain pending jobs while idle, stopping before the next claim when a game starts. */
export async function runSilentBackgroundReviewPass(opts: { isInActiveGame: boolean; autoStart?: boolean; isCancelled?: () => boolean }): Promise<boolean> {
  const cancelled = () => opts.autoStart === false || opts.isInActiveGame || Boolean(opts.isCancelled?.()) || hasForegroundReview();
  if (workerRunning || cancelled()) return false;
  workerRunning = true;
  let didWork = false;
  const seen = new Set<string>();
  try {
    while (!cancelled()) {
      const data = await apiRequest<{ jobs?: any[] }>('/api/v1/reviews/jobs/pending?analysisLevel=normal&limit=20&formulaVersion=ascendra_accuracy_v4');
      const job = data?.jobs?.find((j) => j.analysisLevel === 'normal'); // Full is explicitly requested from the review screen
      if (!job || cancelled() || seen.has(job.id)) break;
      seen.add(job.id);
      const res = await executePendingAnalysisJob(job, undefined, cancelled);
      if (!res.ok) break;
      didWork = true;
    }
    return didWork;
  } catch {
    return didWork;
  } finally {
    workerRunning = false;
  }
}
