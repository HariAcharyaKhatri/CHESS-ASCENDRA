import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import {
  calculatePlayerLevel,
  computeBotReward,
  computeOnlineReward,
  simulateEconomy,
} from '../modules/economy/economyService.js';
import { evaluateArmyUnlock } from '../modules/armies/unlockEvaluator.js';

const FOOLS_MATE_UCI = ['f2f3', 'e7e5', 'g2g4', 'd8h4'];
const SCHOLARS_MATE_UCI = ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7'];

function setupStoreAndPlayer() {
  const config = loadConfig();
  const store = new AscendraStore(config);
  const user = store.createUser({
    username: 'TesterOne',
    email: 'tester@example.com',
    password: 'StrongPassword123!',
  });
  return { config, store, user };
}

/**
 * Drives the real server-authoritative move commit pipeline (`prepareBotCampaignMove` ->
 * `commitBotCampaignMove`) using deterministic legal bot replies that fall into Scholar's Mate.
 * NEVER uses `completeBotMatch` (which Phase 15 strictly blocks from granting trusted rewards!).
 */
function playServerAuthoritativeScholarsMate(store: AscendraStore, userId: string, botId: string) {
  const started = store.startBotMatch(userId, botId, 'campaign', 'white', undefined, {
    skipOpeningMove: true,
  });
  const script: Array<[string, { uci: string; san: string } | null]> = [
    ['e2e4', { uci: 'e7e5', san: 'e5' }],
    ['f1c4', { uci: 'b8c6', san: 'Nc6' }],
    ['d1h5', { uci: 'g8f6', san: 'Nf6' }],
    ['h5f7', null],
  ];
  let lastRes: Record<string, unknown> = {};
  for (const [playerUci, botReply] of script) {
    const prep = store.prepareBotCampaignMove(userId, botId, started.match.id, playerUci, {
      expectedPly: started.match.moves.length,
    });
    if (prep.duplicate) throw new Error('Unexpected duplicate move');
    lastRes = store.commitBotCampaignMove(userId, prep, botReply);
  }
  return {
    started,
    completion: lastRes.completion as ReturnType<AscendraStore['completeBotMatch']>,
  };
}

describe('Official Registry & Mandatory Progression Tests', () => {
  it('loads exactly 27 official bots with exact names and ELO progression', () => {
    const { config } = setupStoreAndPlayer();
    expect(config.registry.bots).toHaveLength(27);
    expect(config.registry.bots[0]).toMatchObject({
      kingName: 'Mochi',
      armyName: 'Sprout Slimes',
      targetElo: 100,
    });
    expect(config.registry.bots[9]).toMatchObject({
      kingName: 'Ignis',
      armyName: 'Fire Salamanders',
      targetElo: 1500,
      requiredOnlineGamesGate: 0,
    });
    expect(config.registry.bots[10]).toMatchObject({
      kingName: 'Zephyros',
      armyName: 'Sky Eagles',
      targetElo: 1600,
      requiredOnlineGamesGate: 1,
    });
    expect(config.registry.bots[26]).toMatchObject({
      kingName: 'Aetherion',
      armyName: 'Celestial Court',
      targetElo: 3200,
      requiredConquestWins: 3,
      requiredOnlineGamesGate: 3000,
      pointsPrice: 500000,
      veteranGamesRequired: 10000,
      veteranWinsRequired: 4000,
    });
  });

  it('1. new player starts strictly at Mochi (100 ELO); higher bots locked', () => {
    const { store, user } = setupStoreAndPlayer();
    const bots = store.listBotsForUser(user.id);
    expect(bots[0].progress.unlocked).toBe(true);
    expect(bots[0].kingName).toBe('Mochi');
    expect(bots.slice(1).every((b) => !b.progress.unlocked)).toBe(true);
  });

  it('2 & 15. defeating Mochi via server-authoritative moves unlocks Gobbo & awards rewards', () => {
    const { store, user } = setupStoreAndPlayer();
    const { started, completion: res } = playServerAuthoritativeScholarsMate(store, user.id, 'bot_mochi_100');
    expect(started.forcedPracticeOnly).toBe(false);

    expect(res.isPracticeOnly).toBe(false);
    expect(res.verificationLevel).toBe('server_authoritative');
    expect(res.xp).toBeGreaterThan(0);
    expect(res.ap).toBeGreaterThan(0);
    expect(res.nextBotUnlocked).toBe('bot_gobbo_400');
    expect(res.armyUnlocked).toBe(true); // Mochi requires 1 conquest win
  });

  it('3. purchasing an army with AP NEVER skips campaign opponents', () => {
    const { store, user } = setupStoreAndPlayer();
    store.mutateAp(user.id, 100000, 'test_grant', null);

    // Purchase Goblin Band (400 ELO, 500 AP) while still on Mochi
    store.unlockArmyByCurrency(user.id, 'goblin_band', 'ap-buy-goblin');

    const bots = store.listBotsForUser(user.id);
    const gobbo = bots.find((b) => b.id === 'bot_gobbo_400')!;
    expect(gobbo.progress.armyOwned).toBe(true);
    expect(gobbo.progress.defeatedOnce).toBe(false);
    expect(gobbo.progress.unlocked).toBe(false); // MUST remain locked in campaign!
  });

  it('4, 5, 6, 7 & 8. player reaches Ignis (1500) without online games; Zephyros (1600) is playable immediately with zero rewards until 1 ranked game', () => {
    const { store, config, user } = setupStoreAndPlayer();
    const botMap = store.botProgress.get(user.id)!;

    // Progress sequentially 100 -> 1500 with 0 online games via server-authoritative moves
    for (let i = 0; i < 10; i++) {
      const bot = config.registry.bots[i];
      const { started } = playServerAuthoritativeScholarsMate(store, user.id, bot.id);
      expect(started.match.mode).toBe('bot_campaign');
      expect(started.forcedPracticeOnly).toBe(false);
    }

    // Ignis defeated -> Zephyros reached
    expect(botMap.get('bot_zephyros_1600')!.unlocked).toBe(true);

    // Trying Zephyros with 0 online games -> playable, but forced Practice Only (0 XP/AP/conquest/achievements)!
    const zStartPractice = store.startBotMatch(user.id, 'bot_zephyros_1600', 'campaign', 'white');
    expect(zStartPractice.forcedPracticeOnly).toBe(true);
    expect(zStartPractice.match.mode).toBe('bot_practice');
    expect(zStartPractice.gate.remainingOnlineGames).toBe(1);

    const apBefore = store.profiles.get(user.id)!.apBalance;
    const xpBefore = store.profiles.get(user.id)!.totalXp;

    const pRes = store.completeBotMatch(user.id, zStartPractice.match.id, {
      uciMoves: SCHOLARS_MATE_UCI,
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: 'zephyros-practice-win',
    });

    expect(pRes.isPracticeOnly).toBe(true);
    expect(pRes.xp).toBe(0);
    expect(pRes.ap).toBe(0);
    expect(pRes.armyUnlocked).toBe(false);
    expect(pRes.nextBotUnlocked).toBeNull();
    expect(store.profiles.get(user.id)!.apBalance).toBe(apBefore);
    expect(store.profiles.get(user.id)!.totalXp).toBe(xpBefore);
    expect(botMap.get('bot_zephyros_1600')!.conquestWins).toBe(0);
    expect(botMap.get('bot_zephyros_1600')!.defeatedOnce).toBe(false);

    // Complete 1 verified ranked game -> gate opens, previous practice win NOT retroactive!
    const prog = store.onlineProgression.get(user.id)!;
    prog.verifiedRankedGames = 1;
    expect(botMap.get('bot_zephyros_1600')!.conquestWins).toBe(0); // NOT retroactive!

    const zStartReal = store.startBotMatch(user.id, 'bot_zephyros_1600', 'campaign', 'white');
    expect(zStartReal.forcedPracticeOnly).toBe(false);
    expect(zStartReal.match.mode).toBe('bot_campaign');
  });

  it('9. Aetherion requires 3 verified conquest wins for Conquest path and grants Godslayer', () => {
    const { store, config, user } = setupStoreAndPlayer();
    store.onlineProgression.get(user.id)!.verifiedRankedGames = 3000;
    store.botProgress.get(user.id)!.get('bot_aetherion_3200')!.unlocked = true;

    for (let i = 1; i <= 2; i++) {
      const { completion: r } = playServerAuthoritativeScholarsMate(store, user.id, 'bot_aetherion_3200');
      expect(r.armyUnlocked).toBe(false);
    }

    const { completion: r3 } = playServerAuthoritativeScholarsMate(store, user.id, 'bot_aetherion_3200');
    expect(r3.armyUnlocked).toBe(true);
    const titles = store.getUserSummary(user.id).titles;
    expect(titles.some((t) => t.label === 'Godslayer')).toBe(true);
    expect(config.gates.finalBoss.conquestPath.titleAwarded).toBe('Godslayer');
  });

  it('10, 11, 12 & 13. Aetherion Veteran unlock checks exact absolute counts with ZERO win-rate percentage rule', () => {
    const { config } = setupStoreAndPlayer();
    const aetherion = config.registry.bots[26];

    const evalCase = (games: number, wins: number) =>
      evaluateArmyUnlock(aetherion, config.gates, {
        verifiedRankedGames: games,
        verifiedRankedWins: wins,
        apBalance: 0,
        fairPlayClean: true,
        reachedBotIds: new Set(),
        botConquestWins: {},
        ownedArmyIds: new Set(),
      });

    // 10,000 games / 3,999 wins -> FAIL
    expect(evalCase(10000, 3999).veteran.eligible).toBe(false);
    // 9,999 games / 5,000 wins -> FAIL
    expect(evalCase(9999, 5000).veteran.eligible).toBe(false);
    // 10,000 games / 4,000 wins -> PASS
    expect(evalCase(10000, 4000).veteran.eligible).toBe(true);
    // 20,000 games / 4,000 wins (20% win rate!) -> PASS (no win rate % rule!)
    expect(evalCase(20000, 4000).veteran.eligible).toBe(true);
    expect(evalCase(20000, 4000).veteran.requiresMinWinRatePercentage).toBe(false);
  });

  it('16. duplicate reward requests cannot double-credit AP, XP or army ownership (unverified replay blocked)', () => {
    const { store, user } = setupStoreAndPlayer();
    const { started, completion: first } = playServerAuthoritativeScholarsMate(store, user.id, 'bot_mochi_100');
    const apAfterFirst = store.profiles.get(user.id)!.apBalance;
    const xpAfterFirst = store.profiles.get(user.id)!.totalXp;

    // Subsequent move / replay attempt on completed match fails cleanly without double-crediting
    expect(() =>
      store.applyBotCampaignMove(user.id, started.match.id, 'e2e4'),
    ).toThrow(/not active/i);
    expect(first.duplicate).toBe(false);
    expect(store.profiles.get(user.id)!.apBalance).toBe(apAfterFirst);
    expect(store.profiles.get(user.id)!.totalXp).toBe(xpAfterFirst);

    // Unverified client replay on a fresh match yields ZERO trusted XP/AP/unlocks!
    const u2 = store.createUser({ username: 'ReplayBlocked', email: 'rb@example.com', password: 'StrongPassword123!' });
    const s2 = store.startBotMatch(u2.id, 'bot_mochi_100', 'campaign', 'white');
    const replay1 = store.completeBotMatch(u2.id, s2.match.id, {
      uciMoves: SCHOLARS_MATE_UCI,
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: 'dup-check-key-001',
    });
    const replay2 = store.completeBotMatch(u2.id, s2.match.id, {
      uciMoves: SCHOLARS_MATE_UCI,
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: 'dup-check-key-001',
    });
    expect(replay1.duplicate).toBe(false);
    expect(replay1.unverifiedReplayBlocked).toBe(true);
    expect(replay1.xp).toBe(0);
    expect(replay1.ap).toBe(0);
    expect(replay1.armyUnlocked).toBe(false);
    expect(replay2.duplicate).toBe(true);
    expect(store.profiles.get(u2.id)!.apBalance).toBe(0);
    expect(store.profiles.get(u2.id)!.totalXp).toBe(0);
  });

  it('rejects bogus checkmate claim when moves do not end in checkmate', () => {
    const { store, user } = setupStoreAndPlayer();
    const started = store.startBotMatch(user.id, 'bot_mochi_100', 'campaign', 'white');
    expect(() =>
      store.completeBotMatch(user.id, started.match.id, {
        uciMoves: ['e2e4', 'e7e5'],
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'fake-mate-key',
      }),
    ).toThrow(/checkmate/i);
  });

  it('simulates unbounded levels and economy inflation / anti-farming decay', () => {
    const { config } = setupStoreAndPlayer();
    expect(calculatePlayerLevel(0)).toBe(1);
    expect(calculatePlayerLevel(100)).toBe(2);
    expect(calculatePlayerLevel(300)).toBe(3);
    expect(calculatePlayerLevel(4500)).toBe(10);
    expect(calculatePlayerLevel(1_000_000)).toBeGreaterThan(100); // unbounded!

    const normal = computeBotReward(config.economy, {
      targetElo: 100,
      result: 'win',
      plyCount: 30,
      isFirstDefeat: false,
      alreadyOwnsArmy: true,
      rewardEligibleWinsPostOwnership: 0,
      isRewardEligible: true,
      isPracticeMode: false,
    });
    const farmed = computeBotReward(config.economy, {
      targetElo: 100,
      result: 'win',
      plyCount: 30,
      isFirstDefeat: false,
      alreadyOwnsArmy: true,
      rewardEligibleWinsPostOwnership: 20,
      isRewardEligible: true,
      isPracticeMode: false,
    });
    expect(farmed.ap).toBeLessThan(normal.ap);

    const sim = simulateEconomy(config.economy, {
      days: 30,
      blitzWinsPerDay: 5,
      rapidWinsPerDay: 2,
      bot100RepeatWinsPerDay: 20,
    });
    expect(sim.totalOnlineAp).toBeGreaterThan(sim.totalBotRepeatAp);

    const blitzLoss = computeOnlineReward(config.economy, {
      timeCategory: 'blitz',
      result: 'loss',
      plyCount: 40,
      opponentRating: 1200,
      playerRating: 1200,
      wasComeback: false,
      isLegitimateCompletion: true,
      isRewardEligible: true,
    });
    expect(blitzLoss.xp).toBeGreaterThanOrEqual(15);
    expect(blitzLoss.xp).toBeLessThanOrEqual(40);
    expect(blitzLoss.ap).toBe(0);
    expect(FOOLS_MATE_UCI.length).toBe(4);
  });
});
