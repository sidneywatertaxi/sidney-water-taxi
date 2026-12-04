// Live boat position from AIS (aisstream.io). The app calls /.netlify/functions/ais every 30 seconds.
// Needs the AISSTREAM_KEY environment variable in Netlify. BOAT_MMSI is optional (defaults to the water taxi).
import { getStore } from '@netlify/blobs';

const MMSI = process.env.BOAT_MMSI || '316041376';
const json = (o) => new Response(JSON.stringify(o), {
  headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
});

function listen(key, ms) {
  return new Promise((resolve) => {
    let done = false, ws;
    const finish = (v) => { if (done) return; done = true; try { ws.close(); } catch (e) {} resolve(v); };
    const timer = setTimeout(() => finish(null), ms);
    try {
      ws = new WebSocket('wss://stream.aisstream.io/v0/stream');
      ws.binaryType = 'arraybuffer';
    } catch (e) { clearTimeout(timer); return resolve(null); }
    ws.onopen = () => ws.send(JSON.stringify({
      APIKey: key,
      BoundingBoxes: [[[48.0, -124.5], [49.5, -122.5]]],
      FiltersShipMMSI: [MMSI],
      FilterMessageTypes: ['PositionReport', 'StandardClassBPositionReport', 'ExtendedClassBPositionReport'],
    }));
    ws.onmessage = (ev) => {
      try {
        const txt = typeof ev.data === 'string' ? ev.data : new TextDecoder().decode(ev.data);
        const m = JSON.parse(txt), md = m.MetaData || {};
        if (String(md.MMSI) !== MMSI || md.latitude == null) return;
        const body = (m.Message || {})[m.MessageType] || {};
        clearTimeout(timer);
        finish({ lat: md.latitude, lon: md.longitude, sog: body.Sog ?? null, hdg: body.TrueHeading ?? null, t: new Date().toISOString() });
      } catch (e) {}
    };
    ws.onerror = () => { clearTimeout(timer); finish(null); };
  });
}

export default async () => {
  let store = null, last = null;
  try { store = getStore('ais'); last = await store.get('last', { type: 'json' }); } catch (e) {}
  // Someone asked in the last 20 seconds: reuse that answer.
  if (last && Date.now() - new Date(last.t) < 20000) return json(last);
  const key = process.env.AISSTREAM_KEY;
  if (!key) return json(last || { lat: null, note: 'AISSTREAM_KEY is not set in Netlify' });
  const fresh = await listen(key, 8000);
  if (fresh) { last = fresh; try { await store.setJSON('last', fresh); } catch (e) {} }
  return json(last || { lat: null });
};
