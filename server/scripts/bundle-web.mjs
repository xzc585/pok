// Edit the markup in public/index.html and the standalone JS/CSS sources.
// The two HTML entry points must work both online and opened as a local file.
import { readFileSync, writeFileSync } from 'node:fs';
import { Script } from 'node:vm';
import { fileURLToPath } from 'node:url';
import { buildSync } from 'esbuild';
const file = name => new URL('../public/' + name, import.meta.url);
const read = name => readFileSync(file(name), 'utf8').replace(/\r\n/g, '\n');
const styles = ['styles.css', 'link.css', 'history.css'];
const scripts = ['sfx.js', 'voice.js', 'voice_chat.js', 'bot_names.js', 'quick_chat.js', 'table_actions.js', 'app.js'];
// Reuse the same scoring code the dealer uses, with the viewer's own cards.
const root = fileURLToPath(new URL('..', import.meta.url));
const evaluator = buildSync({
  absWorkingDir: root,
  stdin: { contents: "export { evaluateBestHand } from './src/game/handEval.ts';", resolveDir: root },
  bundle: true, write: false, target: 'es2020', globalName: 'HandEvaluator',
  format: 'iife', charset: 'utf8', legalComments: 'none',
}).outputFiles[0].text;
const js = evaluator + scripts.map(name => `/* ===== ${name} ===== */\n${read(name).trimEnd()}`).join('\n\n');
const css = styles.map(name => read(name).trimEnd()).join('\n\n');
new Script(js);
if (/<\/script/i.test(js) || /<\/style/i.test(css)) throw new Error('Unexpected closing tag in bundle');
let html = read('index.html');
for (const [tag, id, contents] of [['style', 'pok-bundle', css], ['script', 'pok-js', js]]) {
  const start = '<' + tag + ' id="' + id + '">';
  const end = '</' + tag + '>';
  const pos = html.indexOf(start);
  const close = html.indexOf(end, pos);
  if (pos === -1 || close < pos || html.lastIndexOf(start) !== pos) throw new Error('Check ' + id);
  html = html.slice(0, pos + start.length) + '\n' + contents + '\n  ' + html.slice(close);
}
for (const name of ['index.html', 'pok.html']) {
  if (process.argv.includes('--check')) {
    if (read(name) !== html) throw new Error(name + ' is stale. Run npm run web');
  } else writeFileSync(file(name), html);
}
