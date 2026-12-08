import test from 'node:test';
import assert from 'node:assert/strict';
import { handleRequest } from '../worker/worker.js';
const req=()=>new Request('https://test.invalid/play/abc1234.m3u8');
for (const [session,expected] of [[{},'COUNTRY_MISSING'],[{countryCode:'US'},'COUNTRY_NOT_BR US'],[{countryCode:'xxx'},'COUNTRY_INVALID'],[{countryCode:'US',session:{countryCode:'BR'}},'COUNTRY_CONFLICT']]) {
  test('region: '+expected,async()=>{
    let calls=0;
    const response=await handleRequest(req(),{},async()=>{calls++;return Response.json({...session,sessionToken:'DO_NOT_LEAK'});});
    assert.equal(response.status,403);
    const body=await response.text();
    assert.ok(body.includes(expected));assert.ok(!body.includes('DO_NOT_LEAK'));assert.equal(calls,1);
  });
}
test('region code normalization only',async()=>{
  let calls=0;
  const response=await handleRequest(req(),{},async()=>{calls++;return calls===1?Response.json({countryCode:'br',sessionToken:'mock'}):new Response('#EXTM3U\n#EXT-X-ENDLIST\n');});
  assert.equal(response.status,200);assert.equal(calls,2);
});
