#!/usr/bin/env node
'use strict';
/*
 * Local checks for site/index.html after the second critique (30 Dec 2026).
 * Run: node test_site_security.js [path/to/index.html]
 * No network, no DOM: pure helpers are extracted from the page and executed,
 * the rest is static verification of the shipped markup and scripts.
 */
const fs = require('fs');
const path = require('path');

const file = process.argv[2] || path.join(__dirname, 'site', 'index.html');
const html = fs.readFileSync(file, 'utf8');

let passed = 0;
let failed = 0;
function check(name, cond, detail) {
  if (cond) { passed += 1; console.log('ok   ' + name); }
  else { failed += 1; console.log('FAIL ' + name + (detail ? ' — ' + detail : '')); }
}
function decodeEntities(text) {
  return text
    .replace(/&#x27;/g, "'").replace(/&#39;/g, "'")
    .replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&');
}
// Extract a top-level function declaration by name (brace matching).
function extractFunction(name) {
  const start = html.indexOf('function ' + name + '(');
  if (start === -1) throw new Error('function not found: ' + name);
  let depth = 0;
  for (let i = html.indexOf('{', start); i < html.length; i += 1) {
    if (html[i] === '{') depth += 1;
    else if (html[i] === '}') { depth -= 1; if (depth === 0) return html.slice(start, i + 1); }
  }
  throw new Error('unbalanced function: ' + name);
}

/* ---------- XSS: profile payload must not become HTML ---------- */
const escapeHtml = eval('(' + extractFunction('escapeHtml') + ')');
const payload = '<img src=x onerror="alert(1)">';
const escaped = escapeHtml(payload);
check('CPU payload <img onerror> is escaped, not HTML',
  escaped.indexOf('<img') === -1 && escaped.indexOf('&lt;img') !== -1 && escaped.indexOf('&quot;') !== -1,
  escaped);
check('escapeHtml covers & < > " \'',
  escapeHtml('&<>"\'') === '&amp;&lt;&gt;&quot;&#39;');
// Every innerHTML assignment that interpolates profile/graph/node data escapes it.
const innerHtmlLines = html.split('\n').filter((l) => l.indexOf('innerHTML') !== -1 && l.indexOf('+=') === -1);
const risky = innerHtmlLines.filter((l) =>
  /(nodeName|contour|roleNames|entry\.|e\.code|w\.code|roles\[|autonomy)/.test(l) &&
  l.indexOf('escapeHtml') === -1);
check('innerHTML with profile/graph data goes through escapeHtml', risky.length === 0, risky.join(' | '));
check('builder result lines are escaped',
  /res\.innerHTML = buildOllamaConfig[\s\S]{0,200}escapeHtml\(line\)/.test(html));
check('metrics use textContent, not innerHTML',
  html.indexOf('el.textContent = value;') !== -1);
check('pasted checklist values use textContent',
  html.indexOf("valEl.textContent = entry.value") !== -1);

/* ---------- Google link allowlist ---------- */
const isAllowedGoogleUrl = eval('(' + extractFunction('isAllowedGoogleUrl') + ')');
check('https docs.google.com allowed', isAllowedGoogleUrl('https://docs.google.com/document/d/abc'));
check('https drive.google.com allowed', isAllowedGoogleUrl('https://drive.google.com/file/d/abc'));
check('javascript: rejected', !isAllowedGoogleUrl('javascript:alert(1)'));
check('data: rejected', !isAllowedGoogleUrl('data:text/html,<script>alert(1)</script>'));
check('http docs.google.com rejected', !isAllowedGoogleUrl('http://docs.google.com/document/d/abc'));
check('lookalike host rejected', !isAllowedGoogleUrl('https://docs.google.com.evil.example/doc'));
check('userinfo trick rejected', !isAllowedGoogleUrl('https://docs.google.com@evil.example/doc'));
check('empty rejected', !isAllowedGoogleUrl(''));
check('allowlist used for add/open/imported passport',
  (html.match(/isAllowedGoogleUrl\(/g) || []).length >= 4);

/* ---------- Software checklist parser ---------- */
const parseSoftwareCheckOutput = eval('(' + extractFunction('parseSoftwareCheckOutput') + ')');
const parsed = parseSoftwareCheckOutput([
  'PowerShell 7.4.1',
  'Disk C free: 95.7 GB',
  'OK   python       Python 3.13.3',
  'MISS ollama',
  'STUB pip          Microsoft Store stub',
  'OK   curl.exe     curl 8.9.1',
  'garbage line'
].join('\n'));
check('parser reads OK python with version',
  parsed.python && parsed.python.status === 'ok' && parsed.python.value === 'Python 3.13.3');
check('parser reads MISS ollama', parsed.ollama && parsed.ollama.status === 'miss');
check('parser reads STUB pip', parsed.pip && parsed.pip.status === 'stub');
check('parser reads OK curl.exe', parsed['curl.exe'] && parsed['curl.exe'].status === 'ok');
check('parser reads PowerShell and disk', parsed.powershell.status === 'ok' && parsed.disk.status === 'ok');
check('checklist textarea + apply button exist',
  html.indexOf('id="readinessSwInput"') !== -1 && html.indexOf('id="applyReadinessSw"') !== -1 &&
  html.indexOf('applySoftwareCheck') !== -1 && html.indexOf('renderSoftwareCheck') !== -1);

/* ---------- Windows check command ---------- */
check('Windows tools list uses curl.exe, not bare curl',
  html.indexOf("'winget','curl.exe','nvidia-smi'") !== -1 &&
  html.indexOf("'winget','curl','nvidia-smi'") === -1);
check('Microsoft Store python stub is STUB without invoking it',
  html.indexOf("Microsoft\\WindowsApps\\python.exe") !== -1 &&
  html.indexOf('Microsoft Store stub') !== -1);
check('python OK only with a real version number',
  html.indexOf("'^Python \\d+\\.\\d+(\\.\\d+)?'") !== -1);
// Visible block, data-copy and readiness copy must be the same command.
const cmdlineRe = /<div class="cmdline"(?: style="[^"]*")?>\s*<code>((?:(?!<\/code>).)*)<\/code>\s*<button type="button" class="copy-btn" data-copy="((?:(?!<\/button>).)*)" data-i18n="copy">Copy<\/button>\s*<\/div>/gs;
const cmdlines = [...html.matchAll(cmdlineRe)];
check('all cmdline blocks found', cmdlines.length >= 11, String(cmdlines.length));
const misaligned = cmdlines.filter((m) => decodeEntities(m[1]) !== decodeEntities(m[2]));
check('every visible cmdline equals its data-copy', misaligned.length === 0,
  misaligned.length + ' misaligned');
const readinessSection = html.slice(html.indexOf('<section id="readiness"'), html.indexOf('<section id="matrix"'));
check('readiness command contains curl.exe + STUB logic',
  readinessSection.indexOf('curl.exe') !== -1 && readinessSection.indexOf('STUB') !== -1);
check('readiness copy button copies the visible block',
  html.indexOf("document.querySelector('#readiness .cmdline code')") !== -1 &&
  html.indexOf('cmd.textContent') !== -1);

/* ---------- Profile panel, privacy, SHA, agent, builder, install ---------- */
for (const metric of ['cpu', 'ram', 'gpu', 'vram', 'avx2', 'platform', 'storage', 'power', 'runtimes']) {
  check('profile metric present: ' + metric, html.indexOf('data-metric="' + metric + '"') !== -1);
}
check('storage/power/runtimes read from nested probe profile, unknown when absent',
  html.indexOf('profileStorage') !== -1 && html.indexOf('installed_runtimes') !== -1 &&
  html.indexOf('on_ac_power') !== -1 && html.indexOf("t('metric.unknown')") !== -1);
check('privacy: probe 0.1.1 no personal identifiers, v0.2/other profiles do not publish',
  html.indexOf('no personal identifiers') !== -1 &&
  html.indexOf('profiles from other people may contain machine details: do not publish') !== -1);
check('SHA256 honesty: corruption yes, substituted site no, attestation next step',
  html.indexOf('SHA256 catches file damage, not site substitution') !== -1 &&
  html.indexOf('attestation is the next step') !== -1 &&
  html.indexOf('6689e0ee…5ee') !== -1 &&
  html.indexOf('data-copy="6689e0ee2ac6a90ad435d240e5fadebbecbef0ebb47315de78ccbcdf9a9435ee"') !== -1);
check('AI agent install pinned to tag v0.1.2 with command list',
  html.indexOf('git clone --branch v0.1.2 --depth 1') !== -1 &&
  html.indexOf('git describe --tags --exact-match') !== -1 &&
  html.indexOf('not a floating branch') !== -1);
check('probe download pinned to v0.1.2 release, not main',
  html.indexOf('releases/download/v0.1.2/llmplus-autoprofiler-probe-easy-start-v0.1.2.zip') !== -1 &&
  html.indexOf('releases/download/main/llmplus-autoprofiler-probe-easy-start-v0.1.2.zip') === -1);
check('hero badge and download labels show release 0.1.2, probe stays 0.1.1',
  (html.match(/WINDOWS 0\.1\.2/g) || []).length === 5 &&
  html.indexOf('WINDOWS 0.1.1') === -1 &&
  html.indexOf('0.1.1 easy start ZIP') === -1 &&
  html.indexOf('probe 0.1.1 is verified on XPS 15 9570 only') !== -1);
check('install only missing: winget/brew/apt/dnf/pacman check first',
  html.indexOf("Missing only:") !== -1 && html.indexOf('$missing') !== -1 &&
  (html.match(/missing="\$missing/g) || []).length >= 8);
check('no unattended confirmation flag, no remote script piping command',
  html.indexOf('noconfirm') === -1 && !/curl[^\n<]{0,80}\|\s*(sh|bash)/.test(html));
check('builder: model from profile graph, context/num_gpu marked preset',
  html.indexOf('graphModels') !== -1 && html.indexOf("t('builder.cfg.preset')") !== -1 &&
  html.indexOf('num_ctx=') !== -1 && html.indexOf('num_gpu=') !== -1);
check('Sentinel/Verifier not admitted preserved',
  html.indexOf('Sentinel and Verifier on 3B or weak CPU are candidate, not admitted and not proven') !== -1);
check('main page keeps three steps', html.indexOf('From computer to graph in three steps') !== -1);
for (const layer of ['colibri-research', 'roadmap-layer', 'docs-audit']) {
  check('second layer details: ' + layer,
    new RegExp('<details class="layer[^"]*" id="' + layer + '"').test(html));
}

/* ---------- Dictionaries, syntax, secrets ---------- */
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
let syntaxOk = true;
for (const src of scripts) { try { new Function(src); } catch (e) { syntaxOk = false; console.log(e.message); } }
check('all inline JS parses', syntaxOk);
const i18nStart = html.indexOf('var I18N = ') + 'var I18N = '.length;
const i18nEnd = html.indexOf('\n  };\n\n  window.__MAXIMONS_I18N__', i18nStart);
const I18N = eval('(' + html.slice(i18nStart, i18nEnd + 4) + ')');
const counts = ['en', 'ru', 'es', 'et'].map((l) => Object.keys(I18N[l]).length);
check('RU/EN/ES/ET dictionaries equal size', counts.every((c) => c === counts[0]), counts.join('/'));
const allKeys = new Set([...Object.keys(I18N.en), ...Object.keys(I18N.ru), ...Object.keys(I18N.es), ...Object.keys(I18N.et)]);
const missingKeys = ['en', 'ru', 'es', 'et'].flatMap((l) => [...allKeys].filter((k) => !(k in I18N[l])));
check('no missing dictionary keys', missingKeys.length === 0, missingKeys.join(','));
const usedKeys = [...new Set([...html.matchAll(/data-i18n="([^"]+)"/g)].map((m) => m[1]))];
check('every data-i18n key exists in dictionaries',
  usedKeys.every((k) => k in I18N.en && k in I18N.ru && k in I18N.es && k in I18N.et),
  usedKeys.filter((k) => !(k in I18N.en)).join(','));
check('ET in language menu', html.includes('data-lang="et"') && html.includes('Eesti'));
check('auto language detection with EN fallback', html.includes("navigator.languages") && html.includes("SUPPORTED_LANGS = ['en', 'ru', 'es', 'et']") && html.includes("? code : 'en'"));
check('manual language choice saved', html.includes("localStorage.setItem('maximons-lang'") && html.includes("localStorage.getItem('maximons-lang')"));
const secretPatterns = [
  /sk-[A-Za-z0-9]{20,}/, /ghp_[A-Za-z0-9]{20,}/, /github_pat_[A-Za-z0-9_]{20,}/,
  /AKIA[0-9A-Z]{16}/, /-----BEGIN [A-Z ]*PRIVATE KEY-----/,
  /xox[baprs]-[A-Za-z0-9-]{10,}/, /AIza[0-9A-Za-z_-]{30,}/
];
check('no secrets in page', secretPatterns.every((re) => !re.test(html)));


/* ---------- One-button layer ---------- */
check('hero one button Get my graph + Try demo', html.includes('id="heroDemoBtn"') && html.includes('Get my graph') && html.includes('Try demo'));
check('hash import erases address bar, fallback drag', html.includes('history.replaceState') && html.includes("location.hash.indexOf('#profile=')") && html.includes('one.hashBad'));
check('no irm iex, no uncensored model, no Q2 norm in one-button scripts', !/irm\s+https?:[^\n]*\|\s*iex/.test(html) && !html.includes('gemma-4-26b-a4b-uncensored'));
const decodeProfileHash = eval('(' + extractFunction('decodeProfileHash') + ')');
const prof = { ram_gb: 16, note: 'привет' };
const hash = '#profile=' + encodeURIComponent(Buffer.from(JSON.stringify(prof), 'utf8').toString('base64'));
check('hash decode roundtrip unicode', decodeProfileHash(hash).note === 'привет');
/* Gzipped profile link, as run_probe.bat now builds it. Synthetic profile
   at real XPS 15 size: about 10.6 KB of pretty JSON, which as plain
   base64 is over 14000 chars and blew the 7000 limit on 1 Jan 2027. */
const zlib = require('zlib');
const xpsLike = { ram_gb: 16, vram_gb: 4, avx2: true, note: 'привет', rows: [] };
while (JSON.stringify(xpsLike, null, 2).length < 10603) {
  xpsLike.rows.push({ name: 'device-' + xpsLike.rows.length, detail: 'x'.repeat(80) });
}
const pretty = Buffer.from(JSON.stringify(xpsLike, null, 2), 'utf8');
const gzPayload = zlib.gzipSync(pretty, { level: 9 }).toString('base64url');
check('XPS-size profile: plain base64 over limit, gzip link fits 7000',
  pretty.toString('base64').length > 7000 && gzPayload.length < 7000,
  'plain ' + pretty.toString('base64').length + ' gz ' + gzPayload.length);
const bat = fs.readFileSync(path.join(__dirname, 'probe', 'run_probe.bat'), 'utf8');
check('run_probe.bat gzips to base64url gz. link, fallback kept',
  bat.includes('IO.Compression.GzipStream') && bat.includes('#profile=gz.') &&
  bat.includes(".Replace('+','-').Replace('/','_')") &&
  bat.includes('drag hardware_profile.json onto the site instead'));
check('site unpacks gzip locally with size cap and 4-language message',
  html.includes("new DecompressionStream('gzip')") && html.includes('262144') &&
  ['en','ru','es','et'].every((l) => 'one.hashGzipOld' in I18N[l]));
/* 1 Jan 2027 real run: browser opened, hash erased, graph stayed empty
   and the only error was a 2.2s toast. Import failure must stay visible. */
check('hash import failure is a persistent visible error in 4 languages',
  html.includes('function showHashImportError') && html.includes("$('validatorMessages')") &&
  ['en','ru','es','et'].every((l) => 'one.hashErrTitle' in I18N[l] && 'one.hashBad' in I18N[l]));
check('openLayerForHash cannot throw on #profile= selector',
  html.includes("location.hash.indexOf('#profile=') === 0) return") &&
  html.includes('try { target = document.querySelector(location.hash); } catch (e) { return; }'));
check('hash import also runs on hashchange for a reused tab',
  html.includes("window.addEventListener('hashchange', importProfileFromHash)"));
check('bat link cache-busts stale site copy, profile stays in fragment',
  bat.includes('maximons-autoprofiler/?v=2#profile=gz.') &&
  !bat.includes('maximons-autoprofiler/#profile='));
const pickCandidates = eval('(' + extractFunction('pickCandidates') + ')');
const cands = pickCandidates({ ram_gb: 16, vram_gb: 4, avx2: true });
check('default primary one answer + alternatives', cands[0].kind === 'primary' && cands.length === 5 && cands[0].model === 'qwen2.5:7b');
check('pick public presets only', cands.every(c => ['qwen2.5:7b','qwen2.5-coder:3b'].includes(c.model)));
check('primary button contrast beats generic hover in both themes',
  html.includes('--btn-primary-bg: #4ADE80') && html.includes('--btn-primary-bg: #15803D') &&
  html.includes('.btn.btn-primary:hover, .btn.btn-primary:focus-visible, .btn.btn-primary:active'));
check('language check visible only for active language',
  html.includes('.lang-menu button .check { color: var(--accent); font-size: 11px; visibility: hidden; }') &&
  html.includes('.lang-menu button.active .check { visibility: visible; }') &&
  html.includes("b.setAttribute('aria-checked'"));
const altConfigs = cands.slice(1).map(c => c.context_tokens + '/' + c.num_gpu_preset);
check('alternatives are distinct honest role configs of the same public 3B preset',
  cands.slice(1).every(c => c.model === 'qwen2.5-coder:3b') &&
  new Set(altConfigs).size === 4 && html.includes('one.altSame'));
const buildInstallScript = eval('(' + extractFunction('buildInstallScript') + ')');
const inst = buildInstallScript({ ram_gb: 16, vram_gb: 4, avx2: true });
check('install script missing-only official winget, visible, no pipe shell', inst.includes('Get-Command ollama') && inst.includes('winget install -e --id Ollama.Ollama') && !inst.includes('ExecutionPolicy') && !/\|\s*iex/.test(inst));
const buildNightScript = eval('(' + extractFunction('buildNightScript') + ')');
const night = buildNightScript({ ram_gb: 16, vram_gb: 4, avx2: true });
check('night dry run + schtasks generated not auto', night.includes('Dry run') && night.includes('schtasks /create') && night.includes('does not create the task'));
const agentContract = eval('(' + extractFunction('agentContract') + ')');
const ac = agentContract({ ram_gb: 16, vram_gb: 4, avx2: true, platform: 'windows' }, {});
check('agent JSON detect fit rank pick', !!(ac.detect && ac.fit && ac.rank && ac.pick && ac.pick.kind === 'primary'));

/* Button order regression (1 Jan 2027): graph, check, catalog, deploy, test.
   A corrupted data-i18n attribute once made Deploy render as Model catalog
   and step 4 render as step 3 in every language. */
check('no corrupted data-i18n attributes', !/data-i18n="[^"]*":/.test(html));
const heroActions = html.slice(html.indexOf('hero-actions'), html.indexOf('hero.gatewayNote'));
const heroKeys = [...heroActions.matchAll(/id="(\w+)" data-i18n="([^"]+)">/g)].map((m) => m[2]);
check('hero button order graph demo check catalog deploy test',
  JSON.stringify(heroKeys) === JSON.stringify(['hero.cta1', 'hero.cta2', 'hero.ctaGateway', 'hero.ctaCatalog', 'hero.ctaDeploy', 'hero.ctaAutonomy']),
  heroKeys.join(','));
const flowBlock = html.slice(html.indexOf('id="button-flow"'), html.indexOf('flow.proven'));
const stepKeys = [...flowBlock.matchAll(/<li><b data-i18n="([^"]+)">/g)].map((m) => m[1]);
check('flow steps 1-5 graph check catalog deploy test',
  JSON.stringify(stepKeys) === JSON.stringify(['flow.s1t', 'flow.s2t', 'flow.catT', 'flow.s3t', 'flow.s4t']),
  stepKeys.join(','));
check('catalog strings in their own dictionaries',
  html.includes('"hero.ctaCatalog": "Model catalog"') &&
  html.includes('"hero.ctaCatalog": "Каталог моделей"') &&
  html.includes('"hero.ctaCatalog": "Catálogo de modelos"') &&
  html.includes('"hero.ctaCatalog": "Mudelite kataloog"'));

/* Auto-discovery block regression (2 Jan 2027): the flow.discovery
   paragraph must exist once in the hero flow panel and carry its own
   string in every dictionary, so a stale or partial copy is caught
   before publishing instead of by a live-site check. */
check('auto-discovery block present in 4 languages',
  (html.match(/data-i18n="flow\.discovery"/g) || []).length === 1 &&
  I18N.en['flow.discovery'].startsWith('Auto-discovery and Safe Shell Guard: the gateway check now discovers') &&
  I18N.ru['flow.discovery'].startsWith('Auto-discovery и Safe Shell Guard: проверка шлюза теперь находит') &&
  I18N.es['flow.discovery'].startsWith('Auto-discovery y Safe Shell Guard: la comprobación de la pasarela ahora descubre') &&
  I18N.et['flow.discovery'].startsWith('Auto-discovery ja Safe Shell Guard: värava kontroll leiab nüüd'));

/* Mobile Capability Matrix regression (2 Jan 2027 screenshots):
   narrow screens render one-column cards with field labels inside,
   never squeezed letter-by-letter columns or horizontal swipe. */
check('mobile matrix one-column cards with labels, no swipe',
  html.includes('.matrix-wrap{overflow-x:visible;border:none') &&
  html.includes('table.matrix tbody{display:grid;grid-template-columns:minmax(0,1fr);gap:12px}') &&
  html.includes('table.matrix td{display:block;width:auto') &&
  html.includes('content:attr(data-label)') &&
  html.includes('data-i18n-label') &&
  (html.match(/data-i18n-label="matrix\.h\./g) || []).length === 24 &&
  !html.includes('table.matrix th,table.matrix td{padding:10px 8px;overflow-wrap:anywhere}'));
check('matrix field labels exist in 4 languages',
  ['en','ru','es','et'].every((l) => ['matrix.h.hw','matrix.h.contour','matrix.h.roles','matrix.h.limit'].every((k) => k in I18N[l])));

(async () => {
  const decodeProfileHashAsync = eval('(async ' + extractFunction('decodeProfileHashAsync') + ')');
  const back = await decodeProfileHashAsync('#profile=gz.' + gzPayload);
  check('gzip hash roundtrip XPS-size profile', back.ram_gb === 16 && back.note === 'привет' && back.rows.length === xpsLike.rows.length);
  const legacy = await decodeProfileHashAsync(hash);
  check('legacy plain hash still imports', legacy.note === 'привет');
  /* Exact run_probe.bat format: PowerShell GzipStream bytes, standard
     base64 with padding stripped and +/ replaced by -_, gz. marker,
     no URL encoding. Synthetic XPS-size profile, pretty JSON. */
  const batPayload = zlib.gzipSync(pretty).toString('base64')
    .replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
  const batBack = await decodeProfileHashAsync('#profile=gz.' + batPayload);
  check('exact bat gz base64url format roundtrip XPS-size profile',
    batBack.ram_gb === 16 && batBack.rows.length === xpsLike.rows.length &&
    !/[+/=]/.test(batPayload));
  let rejected = false;
  try { await decodeProfileHashAsync('#profile=gz.not-valid-gzip!!!'); }
  catch (e) { rejected = true; }
  check('broken gz payload rejects instead of silent empty graph', rejected);
  console.log('\n' + passed + ' passed, ' + failed + ' failed');
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.log('FAIL async hash tests — ' + e.message); process.exit(1); });
