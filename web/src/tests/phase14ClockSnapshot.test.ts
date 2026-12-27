import {describe,expect,it} from 'vitest';
import {serverClockSnapshot} from '../chess/onlineAiGame';
describe('authoritative clock snapshots',()=>{
  it('deducts time elapsed on server only, not the client wall clock',()=>{
    expect(serverClockSnapshot(60000,50000,'white',10000,7000)).toEqual({white:57000,black:50000});
    expect(serverClockSnapshot(60000,50000,'black',12000,7000)).toEqual({white:60000,black:45000});
    expect(serverClockSnapshot(1000,2000,'white',10000,7000)).toEqual({white:0,black:2000});
    expect(serverClockSnapshot(1000,2000,'white',1000,2000)).toEqual({white:1000,black:2000});
    expect(serverClockSnapshot(1000,2000,'black',undefined,7000)).toEqual({white:1000,black:2000});
  });
});
