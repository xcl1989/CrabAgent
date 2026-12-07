"""Run unmodified data-analytics CLI scripts in the iOS CPython testbed."""

import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import ssl
import sys
import tempfile


def invoke(root, entry, *args):
    script = root / 'scripts' / entry
    output = io.StringIO()
    previous = sys.argv, sys.path[:], Path.cwd()
    try:
        sys.argv = [str(script), *args]
        os.chdir(root)
        with contextlib.redirect_stdout(output):
            try:
                runpy.run_path(str(script), run_name='__main__')
            except SystemExit as exc:
                if exc.code not in (None, 0):
                    raise RuntimeError(f'{entry} exited with {exc.code}') from exc
    finally:
        sys.argv, sys.path, working_directory = previous
        os.chdir(working_directory)
    return output.getvalue().strip()


assert sys.platform == 'ios', sys.platform
assert ssl.OPENSSL_VERSION and ssl.create_default_context().check_hostname
print(f'PASS TLS runtime: {ssl.OPENSSL_VERSION}', flush=True)
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary) / 'data-analytics'
    shutil.copytree(Path(__file__).parent / 'data-analytics', root)
    result = invoke(root, 'calculator.py', '[["MoM", "(120 - 100) / 100 * 100"]]')
    assert json.loads(result) == ['20'], result
    print(f'PASS iOS CPython {sys.version.split()[0]} calculator: {result}', flush=True)

    if '--dependencies' in sys.argv:
        from mcp import ClientSession
        from mcp.client.sse import sse_client
        import requests

        assert ClientSession and sse_client and requests.Session
        for entry in ('information_get.py', 'execute_dsl_query.py'):
            assert 'usage:' in invoke(root, entry, '--help')
            print(f'PASS {entry} entry point and imports', flush=True)

        # Opt-in read-only business query against a real tenant. The runner
        # only stages the config when API_CONFIG_FILE is set; it is never
        # copied from the skill directory by default.
        if '--live' in sys.argv:
            import re

            models_out = invoke(root, 'information_get.py')
            assert 'ERROR' not in models_out, models_out[-800:]
            # The step-1 script writes the raw model list to its session log;
            # read the exact model/field names from there rather than guessing.
            log_dir = next((root / 'logs').glob('*/step1-get-all-models-models.json'))
            models = json.loads(log_dir.read_text())['models']
            names = [m['tableName'] for m in models]
            print(f'PASS information_get.py live: {len(models)} models', flush=True)
            print('MODEL_NAMES ' + json.dumps(names, ensure_ascii=False), flush=True)

            target = next((m for m in models if '回款业绩' in m['tableName'] and '个人' not in m['tableName']), None)
            assert target, names
            columns = {c['label']: c['columnName'] for c in target['columns']}
            amount = columns['业绩金额']
            year, month = columns['年份'], columns['月份']
            print(f"TARGET_MODEL {target['tableName']} AMOUNT {amount} YEAR {year} MONTH {month}", flush=True)

            # Read-only aggregate for the two most recent complete months, then
            # let the original calculator script compute month-over-month growth
            # from the raw returned values (never a hand-computed intermediate).
            current_year = __import__('datetime').date.today().year
            dsl = json.dumps({
                'modelName': target['tableName'], 'type': 'chart',
                'filters': [{'field': year, 'op': 'eq', 'values': [str(current_year)]}],
                'dimensions': [{'field': month, 'order': 'desc'}],
                'metrics': [{'field': amount, 'type': 'SUM'}], 'limit': 24,
            }, ensure_ascii=False)
            query_out = invoke(root, 'execute_dsl_query.py', dsl)
            (Path(temporary) / 'query.txt').write_text(query_out)
            print('QUERY_RESULT_BEGIN', flush=True)
            print(query_out[-3000:], flush=True)
            print('QUERY_RESULT_END', flush=True)

            # Step 5 of the skill: month-over-month growth on the two most
            # recent complete months, computed by the original calculator from
            # the raw returned values.
            # The script prints the JSON body between decorative separator
            # lines; parse from the first brace instead of matching the text.
            body = query_out[query_out.index('{'):query_out.rindex('}') + 1]
            payload = json.loads(body)
            rows = payload['data']['data']
            dim = next(k for k in rows[0] if k.startswith('dummy_modelDataset'))
            val = next(k for k in rows[0] if not k.startswith('dummy_modelDataset'))
            by_month = {int(r[dim]): r[val] for r in rows}
            latest, previous = max(by_month), max(m for m in by_month if m < max(by_month))
            expr = f'({by_month[latest]} - {by_month[previous]}) / {by_month[previous]} * 100'
            calc = invoke(root, 'calculator.py', json.dumps(
                [[f'{latest}月环比增长(%)', expr]], ensure_ascii=False))
            print(f'LATEST_MONTH {latest} PREVIOUS_MONTH {previous} AMOUNTS {by_month[previous]} {by_month[latest]}', flush=True)
            print(f'PASS calculator.py live MoM: {calc}', flush=True)
