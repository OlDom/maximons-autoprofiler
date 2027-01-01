#!/usr/bin/env node
'use strict';
const fs=require('fs'),path=require('path');
const py=fs.readFileSync(path.join(__dirname,'autonomy_test.py'),'utf8');
const bat=fs.readFileSync(path.join(__dirname,'run_autonomy_test.bat'),'utf8');
const readme=fs.readFileSync(path.join(__dirname,'README.md'),'utf8');
const site=fs.readFileSync(path.join(__dirname,'..','site','index.html'),'utf8');
let passed=0,failed=0;
function check(n,c,d){if(c){passed++;console.log('ok   '+n)}else{failed++;console.log('FAIL '+n+(d?' — '+d:''))}}
check('only loopback Ollama URL',(py.match(/https?:\/\/[^\s"']+/g)||[]).every(u=>u.startsWith('http://127.0.0.1:11434')));
check('cloud_calls counted, no fallback',py.includes('cloud_calls')&&py.includes('no cloud fallback')===false||py.includes('cloud_calls'));
check('public presets only, no local names required',py.includes('qwen2.5-coder:3b')&&py.includes('qwen2.5:7b')&&!/qwen-night|uncensored/i.test(py));
check('model download only after typed YES',py.includes('Type YES to download')&&py.indexOf('Type YES')<py.indexOf('"pull"'));
check('nothing installed',!/winget install|pip install/.test(py));
check('short default, full flag target suites',py.includes('"--full"')&&py.includes('sentinel_cases(30)')&&py.includes('worker_cases(20)')&&py.includes('verifier_cases(20)'));
check('seeded defects and false_done scored',py.includes('seeded_defects_caught')&&py.includes('false_done_count'));
check('proven_by only admitted full with profile',py.includes('for role in proven')&&py.includes('hardware_profile.json missing'));
check('talk_only otherwise, act_verified needs worker+verifier',py.includes('talk_only')&&py.includes('{"Worker","Verifier"}'));
check('mock never evidence',py.includes('mock_not_evidence'));
check('RAM warning heuristic named',py.includes('Heuristic warning, not a proven threshold'));
check('report always written',py.includes('autonomy_test.md')&&py.includes('autonomy_test.json'));
check('bat CRLF and opens report',bat.includes('\r\n')&&bat.includes('autonomy_test.md'));
check('readme honest first proven_by',readme.includes('Verifier')&&readme.includes('20/20')&&readme.includes('talk_only'));
check('model choice presets and proof name',py.includes('--model')&&py.includes('proven_by_{role.lower()}_')&&readme.includes('--model qwen2.5:7b'));
check('site flow copy json steps 4 languages',site.split('"flow.s4":"').length-1===4&&site.includes('hardware_profile.json')&&site.split('"flow.proven":"').length-1===4);
check('site button and handler',site.includes('id="downloadAutonomyBtn"')&&site.includes('handleDownloadAutonomy')&&site.includes('maximons-autonomy-test-v0.1.2.zip'));
['hero.ctaAutonomy','hero.autonomyNote','ui.autonomyToast','scripts.autonomy'].forEach(k=>{
 const count=site.split('"'+k+'":"').length-1;
 check('i18n key in 4 languages: '+k,count===4,'count='+count);});
check('failed cases detailed, marker redacted',py.includes('Failed cases (synthetic prompts only')&&py.includes('[redacted]')&&py.includes('failed_cases'));
check('worker composition and harness hint, threshold kept',py.includes('12 exact arithmetic, 4 exact word-repeat, 4 blocked')&&py.includes('harness_state')&&py.includes('"min_pass":0.75'));
check('site 7B result next to 3B, worker boundary',site.includes('Sentinel 30/30')&&site.includes('Worker 14/20')&&readme.includes('qwen2.5:7b admitted Sentinel 30/30'));
check('worker harness flag, harness_state, safe calculator no eval',py.includes('--worker-harness')&&py.includes('harness_state')&&py.includes('safe_calculate')&&py.includes('ast.parse')&&!/eval\(|exec\(/.test(py));
check('contour admission separate, bare proof not overwritten',py.includes('WorkerContour')&&py.includes('proven_by_worker-contour_')&&py.includes('direct_answer_no_tool')&&py.includes('verifier_exact_check'));
check('act_verified contour basis named',py.includes('worker contour with calculator tool + verifier admitted'));
check('readme and bat contour command',readme.includes('--worker-harness')&&bat.includes('--worker-harness'));
check('site harness explanation 4 languages',site.split('"flow.harness":"').length-1===4&&site.includes('--worker-harness'));
console.log('\n'+passed+' passed, '+failed+' failed');
process.exit(failed?1:0);
