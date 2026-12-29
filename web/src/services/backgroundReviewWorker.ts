import { apiRequest, getStoredToken } from './api';
import { executePendingAnalysisJob, hasForegroundReview } from './reviewSync';

let workerRunning = false;
let cooldownOwner: string | null = null;
const cooldown = new Map<string, number>();
const RETRY_DELAY_MS = 120_000;
const MAX_PER_PASS = 20;
const MAX_EXCLUDED = 100;

/** Drain pending jobs while idle, stopping before the next claim when a game starts. */
export async function runSilentBackgroundReviewPass(opts: { isInActiveGame: boolean; autoStart?: boolean; isCancelled?: () => boolean }): Promise<boolean> {
  const token = getStoredToken();
  const cancelled = () => !token || getStoredToken() !== token || opts.autoStart === false || opts.isInActiveGame || Boolean(opts.isCancelled?.()) || hasForegroundReview();
  if (workerRunning || cancelled()) return false;
  workerRunning = true;
  if (cooldownOwner !== token) {
    cooldown.clear();
    cooldownOwner = token;
  }
  let didWork = false;
  const seen = new Set<string>();
  try {
    while (!cancelled() && seen.size < MAX_PER_PASS) {
      for (const [id, deadline] of cooldown) if (deadline <= performance.now()) cooldown.delete(id);
      const skip = [...new Set([...seen, ...cooldown.keys()])].slice(0, MAX_EXCLUDED);
      const data = await apiRequest<{ jobs?: any[] }>('/api/v1/reviews/jobs/pending?analysisLevel=normal&limit=20&formulaVersion=ascendra_accuracy_v4' +
        (skip.length ? '&exclude=' + encodeURIComponent(skip.join(',')) : ''));
      const job = data?.jobs?.find((j) => j.analysisLevel === 'normal' && typeof j.id === 'string' && !seen.has(j.id) && !cooldown.has(j.id));
      if (!job || cancelled()) break;
      seen.add(job.id);
      let success = false;
      try {
        success = (await executePendingAnalysisJob(job, undefined, cancelled)).ok;
      } catch {
        // Claim races/transient failures must not block unrelated jobs.
      }
      if (success) didWork = true;
      else if (!cancelled()) {
        cooldown.set(job.id, performance.now() + RETRY_DELAY_MS);
        if (cooldown.size > MAX_EXCLUDED - MAX_PER_PASS) cooldown.delete(cooldown.keys().next().value!);
      }
    }
    return didWork;
  } catch {
    return didWork;
  } finally {
    workerRunning = false;
  }
}
