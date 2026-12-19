// Proves the customer returns screen cannot be reached from the application.
// Run from the repository root:  node tests/returns_removed_test.mjs
import { readFileSync } from 'node:fs';

const app = readFileSync(new URL('../app.js', import.meta.url), 'utf8');
const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');

let failures = 0;
const check = (label, ok) => {
    console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}`);
    if (!ok) failures += 1;
};

check('app.js has no returns navigation entry', !app.includes("'returns', '↩'"));
check('app.js has no returns id in any navigation group', !app.includes("'returns'"));
check('app.js route registry has no returns route', !/\breturns\s*:\s*'returnsView'/.test(app));
check('app.js still registers the routes that remain', /invoices\s*:\s*'invoicesView'/.test(app) && /sales\s*:\s*'salesView'/.test(app));
check('index.html does not load returns_v1.js', !html.includes('./returns_v1.js'));
check('index.html still loads app.js', /app\.js\?v=/.test(html));
check('index.html does not load supplier_returns_v1.js', !html.includes('./supplier_returns_v1.js'));
check('supplier screen offers no purchase-return action', !/data-open-supplier-return/.test(readFileSync(new URL('../supplier_v1.js', import.meta.url), 'utf8')));
check('supplier screen has no returns panel', !/supplierReturnsPanel/.test(readFileSync(new URL('../supplier_v1.js', import.meta.url), 'utf8')));

console.log(failures === 0 ? 'returns removal (source): ALL CHECKS PASSED' : `returns removal (source): ${failures} CHECK(S) FAILED`);
process.exit(failures === 0 ? 0 : 1);
