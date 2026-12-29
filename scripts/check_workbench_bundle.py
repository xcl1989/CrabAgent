"""Fail before packaging if the frozen chat tool cannot register Bash sources."""
import sys

from PyInstaller.archive.readers import CArchiveReader


def check(path):
    archive = CArchiveReader(path)
    modules = archive.open_embedded_archive(next(name for name in archive.toc if name.endswith('.pyz')))
    tool = 'crabagent.core.agent.tools.workbench'
    required = (
        tool,
        'crabagent.serve.services.workbench_bash',
        'crabagent.serve.services.workbench_external',
        'openpyxl',
    )
    for name in required:
        if name not in modules.toc:
            raise SystemExit(f'Missing workbench module: {name}')
    constants = modules.extract(tool).co_consts
    if not any(isinstance(v, tuple) and 'create_bash_source' in v for v in constants):
        raise SystemExit('Frozen workbench tool lacks create_bash_source')
    print('Workbench Bash source registration: present')


if __name__ == '__main__':
    check(sys.argv[1])
