import { describe, expect, it, vi } from 'vitest';
import { apiRequest } from './api';
import { executePendingAnalysisJob } from './reviewSync';
import { runSilentBackgroundReviewPass } from './backgroundReviewWorker';
vi.mock('./api', () => ({apiRequest:vi.fn(),getStoredToken:()=> 'fixture-token'}));
vi.mock('./reviewSync', () => ({executePendingAnalysisJob:vi.fn(), hasForegroundReview: () => false}));
describe('idle review worker', () => {
 it('does not start when the Auto-Start preference is off', async () => {
   vi.clearAllMocks();
   expect(await runSilentBackgroundReviewPass({isInActiveGame:false,autoStart:false})).toBe(false);
   expect(apiRequest).not.toHaveBeenCalled();
   expect(executePendingAnalysisJob).not.toHaveBeenCalled();
 });
 it('drains multiple jobs', async () => {
   vi.mocked(apiRequest).mockResolvedValueOnce({jobs:[{id:'1',analysisLevel:'normal'}]}).mockResolvedValueOnce({jobs:[{id:'2',analysisLevel:'normal'}]}).mockResolvedValueOnce({jobs:[]});
   vi.mocked(executePendingAnalysisJob).mockResolvedValue({ok:true,message:'saved'});
   expect(await runSilentBackgroundReviewPass({isInActiveGame:false})).toBe(true);
   expect(executePendingAnalysisJob).toHaveBeenCalledTimes(2);
 });
 it('rotates past a cancelled job and excludes it on later passes', async () => {
   vi.clearAllMocks();
   const stalled={id:'stalled',analysisLevel:'normal'};
   const short={id:'short',analysisLevel:'normal'};
   vi.mocked(apiRequest).mockImplementation(async (path) => ({
     jobs:new URL(path,'https://fixture.invalid').searchParams.get('exclude')?.includes('stalled')
       ? [short] : [stalled,short],
   }));
   vi.mocked(executePendingAnalysisJob).mockImplementation(async (job)=>({ok:job.id!=='stalled', message:'fixture'}));
   expect(await runSilentBackgroundReviewPass({isInActiveGame:false})).toBe(true);
   expect(vi.mocked(executePendingAnalysisJob).mock.calls.map(([job])=>job.id)).toEqual(['stalled','short']);
   vi.clearAllMocks();
   expect(await runSilentBackgroundReviewPass({isInActiveGame:false})).toBe(true);
   expect(vi.mocked(executePendingAnalysisJob).mock.calls.map(([job])=>job.id)).toEqual(['short']);
   expect(String(vi.mocked(apiRequest).mock.calls[0][0])).toContain('exclude=stalled');
 });
 it('stops on game start without claiming further jobs', async () => {
   vi.clearAllMocks();
   let cancelled=false;
   vi.mocked(apiRequest).mockResolvedValue({jobs:[{id:'3',analysisLevel:'normal'}]});
   vi.mocked(executePendingAnalysisJob).mockImplementation(async()=>{cancelled=true; return {ok:true,message:'saved'}});
   await runSilentBackgroundReviewPass({isInActiveGame:false,isCancelled:()=>cancelled});
   expect(executePendingAnalysisJob).toHaveBeenCalledTimes(1);
   expect(apiRequest).toHaveBeenCalledTimes(1);
 });
});
