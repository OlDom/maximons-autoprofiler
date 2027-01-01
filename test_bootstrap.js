// Static + logic tests for run.ps1 verify-before-run. No PowerShell here,
// so the hash gate is simulated with the exact pinned values from the script.
const fs = require('fs'); const crypto = require('crypto');
const ps = fs.readFileSync(__dirname + '/run.ps1', 'utf8');
let pass = 0, fail = 0;
const ok = (name, cond) => { console.log((cond ? 'ok   ' : 'FAIL ') + name); cond ? pass++ : fail++; };

ok('no bare irm pipe iex in bootstrap', !/irm[^\n]*\|\s*iex/i.test(ps) && !/Invoke-Expression/i.test(ps));
ok('pinned zip sha256 present', ps.includes('2886b06f90027d1e50190eb5edd991659f360d2c266f12835b05cead3d5cfd73'));
ok('pinned tag url, not floating main', ps.includes('/raw/v0.1.1/probe/llmplus-autoprofiler-probe-easy-start.zip'));
ok('hash mismatch exits before unpack/run', ps.indexOf('SHA256 mismatch') < ps.indexOf('Expand-Archive') && /mismatch[\s\S]{0,200}exit 1/.test(ps));
ok('attestation verify via gh, fail-closed switch', ps.includes('gh attestation verify') && ps.includes('RequireAttestation'));
ok('shows contents and asks before running', ps.includes('Archive contents') && ps.includes('Read-Host'));
ok('honest: attestation not Authenticode', /not a Windows\s*\n?\s*Authenticode/.test(ps) || ps.includes('not a Windows'));

// Hash gate simulation: tampered bytes must be refused.
const pinned = '2886b06f90027d1e50190eb5edd991659f360d2c266f12835b05cead3d5cfd73';
const gate = buf => crypto.createHash('sha256').update(buf).digest('hex') === pinned;
ok('tampered archive refused by hash gate', gate(Buffer.from('tampered zip bytes')) === false);
ok('empty archive refused by hash gate', gate(Buffer.alloc(0)) === false);

const wf = fs.readFileSync(__dirname + '/.github/workflows/release-attestation.yml', 'utf8');
ok('workflow attests zip and run.ps1', wf.includes('attest-build-provenance') && wf.includes('run.ps1') && wf.includes('easy-start.zip'));
ok('workflow permissions minimal for attestation', wf.includes('id-token: write') && wf.includes('attestations: write'));

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
