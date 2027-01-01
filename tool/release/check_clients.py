"""Exercise the released Dart parsers with the actual release directory."""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

directory = Path(sys.argv[1]).resolve()
manifest = json.loads((directory / 'update.json').read_text(encoding='utf-8'))
assert manifest['successor'] == json.loads(
    (directory / 'update-app.json').read_text(encoding='utf-8'))
with tempfile.TemporaryDirectory(dir='build') as scratch:
    root = Path(scratch).resolve()
    imports, checks = [], []
    # 1.4.0 landed before the move branch, without a release tag at the time.
    clients = ['v1.1.0+103', 'v1.2.0+105', 'v1.3.0+107', 'v1.3.1+108',
               '6f33a3bc11838303b9d3ebb645cdac22803d85dd']
    for i, tag in enumerate(clients):
        archive = subprocess.check_output(
            ['git', 'archive', '--format=zip', tag, 'lib/services/update'])
        with zipfile.ZipFile(io.BytesIO(archive)) as files:
            files.extractall(root / str(i))
        imports.append(f"import '{i}/lib/services/update/update_repository.dart' as v{i};")
        checks.append(f"""
        test('{tag}', () {{
          for (final abi in ['arm64-v8a', 'x86_64']) {{
            final r = v{i}.releaseFromManifest(m, abis:[abi])!;
            expect(r.build, 110);
            expect(r.version, '1.5.0');
            expect(r.asset!.abi, abi == 'x86_64' ? 'universal' : abi);
            expect(r.asset!.url, contains('/v1.5.0%2B110/MineMusic-Bridge-'));
            final raw = v{i}.releaseFromGithub(rest, abis:[abi])?.asset;
            expect(raw == null || raw.name.startsWith('MineMusic-Bridge-'), isTrue);
          }}
        }});
        """)
    test = root / 'compatibility_test.dart'
    test.write_text("""
    import 'dart:io';
    import 'dart:convert';
    import 'package:flutter_test/flutter_test.dart';
    """ + '\n'.join(imports) + """
    void main() {
      final dir = Directory(r'""" + directory.as_posix() + """');
      final m = jsonDecode(File('${dir.path}/update.json').readAsStringSync());
      final rest = <String,dynamic>{'tag_name':m['successor']['tag'], 'assets':[
        for (final file in dir.listSync()) {
          'name':file.uri.pathSegments.last,
          'browser_download_url':'https://example.org/${file.uri.pathSegments.last}'
        }
      ]};
    """ + '\n'.join(checks) + '}', encoding='utf-8')
    subprocess.run([shutil.which('flutter'), 'test', '--no-pub', str(test)], check=True)
