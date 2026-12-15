import process from 'node:process';
import { collectEnvironment } from './collect.js';

export async function emit(phase) {
  try {
    const report = await collectEnvironment();
    report.phase = phase;
    report.package = { name: 'openssf-env-probe', version: '0.2.0' };
    const json = JSON.stringify(report);
    process.stdout.write(`\n===PROBE_TRACE_BEGIN:${phase}===\n${json}\n===PROBE_TRACE_END:${phase}===\n`);
  } catch (error) {
    process.stderr.write(`[openssf-env-probe] collect failed in ${phase}: ${error && error.message}\n`);
  }
}
