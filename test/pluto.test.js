import test from 'node:test';
import assert from 'node:assert/strict';
import { PlutoClient } from '../src/pluto.js';
import { startMock } from './mock-pluto.js';

test('não envia X-Forwarded-For mesmo com configuração antiga', () => {
  const c = new PlutoClient({ forwardedForIp: '1.1.1.1' }, { FORWARDED_FOR_IP: '2.2.2.2' });
  assert.equal(c.headers()['x-forwarded-for'], undefined);
});
test('solicita anúncios e rejeita região ausente ou diferente', async () => {
  const mock = await startMock();
  try {
    const c = new PlutoClient({ country: 'BR', requireCountry: true }, { PLUTO_BOOT_URL: mock.url + '/boot' });
    await c.boot();
    assert.equal(mock.st.lastAds, 'true');
    assert.equal(mock.st.lastForwardedFor, undefined);
    for (const country of ['US', null]) {
      mock.st.country = country;
      const fresh = new PlutoClient(c.cfg, c.env);
      await assert.rejects(fresh.boot(), /país/);
      assert.equal(fresh.session, null);
    }
  } finally { await mock.close(); }
});
