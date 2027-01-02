#!/usr/bin/env node
'use strict';
/* Static audit for gateway deploy. No PowerShell on this machine, so this
   proves the shipped text and safety gates, not a Windows run.
   Run: node gateway/test_gateway_deploy.js */
const fs = require('fs');
const path = require('path');
const ps1 = fs.readFileSync(path.join(__dirname, 'deploy_gateway.ps1'), 'utf8');
const bat = fs.readFileSync(path.join(__dirname, 'deploy_gateway.bat'), 'utf8');
const readme = fs.readFileSync(path.join(__dirname, 'README_DEPLOY.md'), 'utf8');
const site = fs.readFileSync(path.join(__dirname, '..', 'site', 'index.html'), 'utf8');
const guard = fs.readFileSync(path.join(__dirname, 'safe_shell_guard.ps1'), 'utf8');
const guardPy = fs.readFileSync(path.join(__dirname, 'safe_shell_guard.py'), 'utf8');
let passed = 0, failed = 0;
function check(name, cond, detail) {
  if (cond) { passed += 1; console.log('ok   ' + name); }
  else { failed += 1; console.log('FAIL ' + name + (detail ? ' — ' + detail : '')); }
}
check('plan shown and typed YES required before installs',
  ps1.includes("Write-Host 'Plan:'") &&
  ps1.includes("Read-Host 'Type YES") &&
  ps1.indexOf("Read-Host 'Type YES") < ps1.indexOf('& winget install'));
check('confirmation is exact YES, refusal installs nothing',
  ps1.includes("$answer -ceq 'YES'") &&
  ps1.includes('Nothing was installed or downloaded'));
check('only missing Ollama via official winget id',
  ps1.includes('winget install -e --id Ollama.Ollama --source winget') &&
  ps1.includes('if (-not $ollamaExe)'));
check('Python only when no real Python, exact winget id',
  ps1.includes('winget install -e --id Python.Python.3.12 --source winget') &&
  ps1.includes('if (-not $pythonBefore)') &&
  ps1.includes('WindowsApps'));
check('no blanket winget agreement acceptance',
  !/accept-package-agreements|accept-source-agreements/.test(ps1));
check('only two public preset models can be pulled',
  ps1.includes("$allowed = @('qwen2.5-coder:3b', 'qwen2.5:7b')") &&
  ps1.includes('& $ollamaExe pull $model') &&
  !/qwen-night|uncensored/i.test(ps1));
check('graph primary used, otherwise minimal 3B, 7B needs graph reason',
  ps1.includes('maximon_graph.json') &&
  ps1.includes('primary named in maximon_graph.json') &&
  ps1.includes('no maximon_graph.json next to deploy; minimal sufficient preset') &&
  ps1.includes('15 GB class RAM with AVX2'));
check('model pull skipped when already present, idempotent',
  ps1.includes('already downloaded; pull skipped') &&
  ps1.includes('install skipped'));
check('Ollama started locally only when API silent',
  ps1.includes("Start-Process -FilePath $ollamaExe -ArgumentList 'serve'") &&
  ps1.includes('127.0.0.1:11434/api/version'));
check('generation test local with token limit',
  ps1.includes('127.0.0.1:11434/api/generate') &&
  ps1.includes('num_predict = 8') && ps1.includes('temperature = 0'));
check('only loopback URLs in ps1',
  (ps1.match(/https?:\/\/[^\s'"]+/g) || []).every((u) => u.indexOf('http://127.0.0.1') === 0),
  (ps1.match(/https?:\/\/[^\s'"]+/g) || []).join(','));
check('no cloud, keys, LiteLLM install or remote script piping',
  !/\$env:[A-Za-z_]*(KEY|TOKEN|SECRET|PASSWORD)/i.test(ps1) &&
  !/pip install litellm|Invoke-Expression|\biex\b|irm\b/.test(ps1) &&
  ps1.includes('LiteLLM was noted only'));
check('paths masked in report',
  ps1.includes("'%USERPROFILE%'") && ps1.includes('Users\\\\'));
check('report separates present, installed and rollback',
  ps1.includes('already_present') && ps1.includes('installed_by_deploy') &&
  ps1.includes('rollback_text_only') &&
  ps1.includes('gateway_deploy.md') && ps1.includes('gateway_deploy.json'));
check('failure still writes report and exits nonzero',
  ps1.includes("verdict = 'not_deployed'") && ps1.includes('exit 1'));
check('presence and generation are not autonomy proof',
  ps1.includes('not proof of quality or autonomy'));
check('bat explains confirmation and opens report',
  bat.includes('type YES') && bat.includes('deploy_gateway.ps1') &&
  bat.includes('gateway_deploy.md'));
check('bat and ps1 CRLF for Windows', bat.includes('\r\n') && ps1.includes('\r\n'));
check('readme honest first Windows run still owed',
  readme.includes('not yet run on Windows') &&
  readme.includes('even a bad one'));
check('site deploy button markup and handler',
  site.includes('id="downloadGatewayDeployBtn"') &&
  site.includes('handleDownloadGatewayDeploy') &&
  site.includes('releases/download/v0.1.2/maximons-gateway-deploy-v0.1.2.zip'));
['hero.ctaDeploy', 'hero.deployNote', 'ui.deployToast', 'scripts.deploy'].forEach((k) => {
  const count = site.split('"' + k + '":"').length - 1;
  check('i18n key in 4 languages: ' + k, count === 4, 'count=' + count);
});
check('site says deploy asks before installing in all languages',
  site.includes('asks YES before installing') &&
  site.includes('спрашивает YES перед установкой') &&
  site.includes('pide YES antes de instalar') &&
  site.includes('küsib YES enne installimist'));
check('weights audit overlay manifest',ps1.includes('Get-WeightsManifest')&&ps1.includes('maximon_overlay.json')&&ps1.includes('weights_manifest.py')&&readme.includes('Weights audit'));
/* Safe Shell Guard. */
check('guard loaded before detection, fail closed when missing',
  ps1.includes(". $guardPath") &&
  ps1.indexOf('. $guardPath') < ps1.indexOf('$pythonBefore = Find-RealPython') &&
  ps1.includes('refusing to run external commands unguarded'));
check('every external command guarded before it runs',
  (ps1.match(/Invoke-GuardCheck/g) || []).length >= 6 &&
  ps1.indexOf("Invoke-GuardCheck ('\"' + $Exe") < ps1.indexOf('Process]::Start') &&
  ps1.indexOf("Invoke-GuardCheck 'winget install -e --id Python.Python.3.12") <
    ps1.indexOf('& winget install -e --id Python.Python.3.12') &&
  ps1.indexOf("Invoke-GuardCheck 'winget install -e --id Ollama.Ollama") <
    ps1.indexOf('& winget install -e --id Ollama.Ollama') &&
  ps1.indexOf('\" serve') < ps1.indexOf('Start-Process -FilePath $ollamaExe') &&
  ps1.indexOf('\" pull ') < ps1.indexOf('& $ollamaExe pull $model'));
check('guard allowlist exact in ps1 and py mirrors',
  guard.includes("'ollama.ollama'") && guard.includes("'python.python.3.12'") &&
  guard.includes("'qwen2.5:7b'") && guard.includes("'qwen2.5-coder:3b'") &&
  guardPy.includes('"ollama.ollama"') && guardPy.includes('"qwen2.5:7b"') &&
  guard.includes('weights_manifest.py') && guardPy.includes('weights_manifest.py'));
check('guard blocks destructive, chaining, encoded and remote code',
  ['remove-item', 'shutdown', 'format', 'encodedcommand', 'executionpolicy',
   'shell_metacharacter', 'destructive_or_shell_verb', 'model_not_preset',
   'winget_id_not_allowed'].every((s) => guard.includes(s) && guardPy.includes(s)));
check('guard journal of blocks, redacted, in report and bat',
  guard.includes('safe_guard_journal.jsonl') &&
  guard.includes('command_sha256') && guard.includes('command_redacted') &&
  ps1.includes('safe_guard = [ordered]@{') &&
  ps1.includes('commands_checked') &&
  bat.includes('safe_shell_guard.ps1') && bat.includes('safe_guard_journal.jsonl'));
check('guard ps1 CRLF, readme honest about scope',
  guard.includes('\r\n') &&
  readme.includes('Safe Shell Guard') &&
  readme.includes('not a') && readme.includes('sandbox') &&
  readme.includes('test_safe_guard.py'));

console.log('\n' + passed + ' passed, ' + failed + ' failed');
process.exit(failed ? 1 : 0);
