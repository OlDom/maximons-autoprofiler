#!/usr/bin/env node
'use strict';
/* Static audit for the gateway checker. No PowerShell on this machine,
   so this proves the shipped text, not a Windows run.
   Run: node gateway/test_gateway_check.js */
const fs = require('fs');
const path = require('path');
const ps1 = fs.readFileSync(path.join(__dirname, 'check_gateway.ps1'), 'utf8');
const bat = fs.readFileSync(path.join(__dirname, 'check_gateway.bat'), 'utf8');
const readme = fs.readFileSync(path.join(__dirname, 'README.md'), 'utf8');
const site = fs.readFileSync(path.join(__dirname, '..', 'site', 'index.html'), 'utf8');

let passed = 0, failed = 0;
function check(name, cond, detail) {
  if (cond) { passed += 1; console.log('ok   ' + name); }
  else { failed += 1; console.log('FAIL ' + name + (detail ? ' — ' + detail : '')); }
}

/* Install commands exist only as next_command text, never executed. */
const execLines = ps1.split(/\r?\n/).filter((l) =>
  /Invoke-Tool|Start-Process|Invoke-Expression|iex\b|& \$/.test(l));
check('no install command is executed',
  !execLines.some((l) => /winget install|pip install|ollama pull|ensurepip|wsl --install/.test(l)),
  execLines.join(' | '));
check('no downloads, deletes or policy changes in ps1',
  !/Invoke-WebRequest|DownloadFile|Remove-Item|Set-ExecutionPolicy|New-Item|Set-ItemProperty/.test(ps1));
check('only loopback network contact',
  (ps1.match(/https?:\/\/[^\s'"]+/g) || []).every((u) => u.indexOf('http://127.0.0.1') === 0),
  (ps1.match(/https?:\/\/[^\s'"]+/g) || []).join(','));
check('no key or token environment reads',
  !/\$env:[A-Za-z_]*(KEY|TOKEN|SECRET|PASSWORD)/i.test(ps1) && !/Get-ChildItem Env/.test(ps1));
check('user profile path redacted in report', ps1.includes("'%USERPROFILE%'"));

/* Coverage of the promised checks. */
['windows','powershell','python','pip','winget','git','node','curl','docker','wsl2',
 'ollama','ollama_api','models','preset_model','litellm','litellm_port','disk','ram','gpu']
 .forEach((id) => check('check present: ' + id, ps1.includes("'" + id + "'")));
check('Microsoft Store python stub named as missing',
  ps1.includes('WindowsApps') && ps1.includes('Microsoft Store stub'));
check('python version requires a real number',
  ps1.includes("Python\\s+(\\d+\\.\\d+\\.\\d+)"));
check('ollama models from local api tags', ps1.includes('127.0.0.1:11434/api/tags'));
check('public presets only', ps1.includes('qwen2.5-coder:3b') && ps1.includes('qwen2.5:7b') &&
  !/qwen-night|uncensored/i.test(ps1));
check('report files md and json', ps1.includes('gateway_check.md') && ps1.includes('gateway_check.json'));
check('verdict core vs optional separated',
  ps1.includes('coreMissing') && ps1.includes('optional_missing'));
check('presence is not proof wording', ps1.includes('not proof of quality or autonomy'));
check('tool runs have timeouts', ps1.includes('WaitForExit') && ps1.includes('TimeoutSec'));

/* Bat launcher. */
check('bat double-click path, ps1 beside it, opens report',
  bat.includes('check_gateway.ps1') && bat.includes('gateway_check.md') &&
  bat.includes('installs nothing'));
check('bat and ps1 CRLF for Windows',
  bat.includes('\r\n') && ps1.includes('\r\n'));
check('readme honest about unrun Windows proof',
  readme.includes('Not yet run on a real Windows machine'));

/* Site button in four languages. */
check('site gateway button markup and handler',
  site.includes('id="downloadGatewayBtn"') && site.includes('handleDownloadGateway') &&
  site.includes('releases/download/v0.1.2/maximons-gateway-check-v0.1.2.zip'));
['hero.ctaGateway', 'hero.gatewayNote', 'ui.gatewayToast', 'scripts.gateway'].forEach((k) => {
  const count = site.split('"' + k + '":"').length - 1;
  check('i18n key in 4 languages: ' + k, count === 4, 'count=' + count);
});
check('site says checker installs nothing in all languages',
  site.includes('It installs and downloads nothing') &&
  site.includes('Ничего не устанавливает и не скачивает') &&
  site.includes('No instala ni descarga nada') &&
  site.includes('ei installi ega laadi midagi alla'));

console.log('\n' + passed + ' passed, ' + failed + ' failed');
process.exit(failed ? 1 : 0);
