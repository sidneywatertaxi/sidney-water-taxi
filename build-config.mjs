// Netlify runs this on each deploy. If SUPABASE_URL and SUPABASE_ANON_KEY are set in Netlify,
// it writes them into config.js. Otherwise config.js is left as it is in the repo.
import { writeFileSync } from 'node:fs';
const url = process.env.SUPABASE_URL, key = process.env.SUPABASE_ANON_KEY;
if (url && key) {
  writeFileSync('config.js', `window.SWT_CFG=${JSON.stringify({ url, key })};\n`);
  console.log('config.js written from Netlify environment variables');
} else console.log('Using config.js from the repo');
