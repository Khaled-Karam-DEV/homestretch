// The same checks here and on GitHub:  dart run tool/check.dart [part ...]
// Parts: format analyze guard test database browser web apk.
// No part means format, analyze, guard, test and web. `database` needs Docker,
// `browser` needs Chrome and its chromedriver.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const parts = {
  'format': [
    'dart',
    'format',
    '--output=none',
    '--set-exit-if-changed',
    'lib',
    'test',
    'tool',
    'integration_test',
    'test_driver',
    'film',
  ],
  'analyze': ['flutter', 'analyze', '--fatal-infos'],
  'test': ['flutter', 'test', '--exclude-tags=database'],
  'web': ['flutter', 'build', 'web', '--release', '--no-web-resources-cdn'],
  'apk': ['flutter', 'build', 'apk', '--debug'],
};

Future<void> main(List<String> args) async {
  final wanted = args.isEmpty ? ['format', 'analyze', 'guard', 'test', 'web'] : args;
  final failed = <String>[];
  for (final part in wanted) {
    stdout.writeln('\n== $part');
    final int code;
    if (part == 'guard') {
      final found = await guard();
      found.forEach(stdout.writeln);
      code = found.length;
    } else if (part == 'database') {
      code = await database();
    } else if (part == 'browser') {
      code = await browser();
    } else {
      final command = parts[part];
      if (command == null) {
        stderr.writeln('Unknown part "$part"');
        exit(64);
      }
      code = await run(command);
    }
    if (code != 0) failed.add(part);
    if (part == 'test' && (Platform.environment['SUPABASE_URL'] ?? '').isEmpty) {
      stdout.writeln('Skipped: test/server. It needs a Supabase of your own, see the README.');
    }
  }
  if (failed.isNotEmpty) {
    stderr.writeln('\nFailed: ${failed.join(', ')}');
    exit(1);
  }
  stdout.writeln('\nAll good: ${wanted.join(', ')}');
}

Future<int> run(List<String> command, {Map<String, String>? environment}) async {
  final p = await Process.start(
    command.first,
    command.skip(1).toList(),
    runInShell: true,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
  );
  return p.exitCode;
}

/// The whole app in a real Chrome.
Future<int> browser() async {
  final dir = Platform.environment['CHROMEWEBDRIVER'];
  final Process driver;
  try {
    driver = await Process.start(dir == null ? 'chromedriver' : '$dir/chromedriver', ['--port=4444']);
  } on ProcessException {
    stderr.writeln('chromedriver is needed for this part');
    return 1;
  }
  unawaited(driver.stdout.drain<void>());
  unawaited(driver.stderr.drain<void>());
  try {
    return await run([
      'flutter',
      'drive',
      '--driver=test_driver/integration_test.dart',
      '--target=integration_test/main_path_test.dart', //
      '--device-id=web-server', '--browser-name=chrome', '--headless', '--release', '--no-web-resources-cdn',
    ]);
  } finally {
    driver.kill();
  }
}

/// All migrations from zero on an empty Postgres, then the rules against it.
Future<int> database() async {
  const name = 'homestretch_check_db', port = '55434';
  Future<ProcessResult> docker(List<String> args) => Process.run('docker', args);
  await docker(['rm', '-f', name]);
  final up = await docker(
    [
      'run',
      '-d',
      '--name',
      name,
      '-e',
      'POSTGRES_PASSWORD=test',
      '-p',
      '127.0.0.1:$port:5432',
      'postgres:17-alpine@sha256:84962f84a57fd2e6333de040999ad81cb6497e10bbf428579955fec06c5db325',
    ], //
  );
  if (up.exitCode != 0) {
    stderr.writeln('Docker is needed for this part. ${up.stderr}');
    return 1;
  }
  try {
    // The image starts once for itself, without a network, before it is really up.
    var ready = false;
    for (var i = 0; i < 60 && !ready; i++) {
      ready = (await docker(['exec', name, 'pg_isready', '-q', '-h', '127.0.0.1'])).exitCode == 0;
      if (!ready) await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!ready) {
      stderr.writeln('The database did not start');
      return 1;
    }
    final migrations = [
      for (final f in Directory('supabase/migrations').listSync().whereType<File>())
        if (f.path.endsWith('.sql')) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final file in [File('supabase/tests/supabase_stub.sql'), ...migrations]) {
      final p = await Process.start('docker', [
        'exec',
        '-i',
        name,
        'psql',
        '-U',
        'postgres',
        '-v',
        'ON_ERROR_STOP=1',
        '-q',
      ]);
      final said = p.stderr.transform(utf8.decoder).join();
      unawaited(p.stdout.drain<void>());
      p.stdin.add(file.readAsBytesSync());
      await p.stdin.close();
      if (await p.exitCode != 0) {
        stderr.writeln('${file.path}: ${await said}');
        return 1;
      }
    }
    return await run(['flutter', 'test', '--tags=database', 'test/database'], environment: {'TEST_DB_PORT': port});
  } finally {
    await docker(['rm', '-f', name]);
  }
}

/// Files in git that must not be public. Values are never printed.
Future<List<String>> guard() async {
  final list = await Process.run('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard']);
  if (list.exitCode != 0) return ['git could not list the files, so nothing was checked'];
  final out = <String>[];
  for (final name in (list.stdout as String).split('\u0000').where((n) => n.isNotEmpty)) {
    final file = File(name);
    if (!file.existsSync()) continue;
    if (forbiddenName(name)) out.add('$name: this file must not be in the repo');
    final bytes = file.readAsBytesSync();
    if (bytes.contains(0)) continue;
    for (final what in problemsIn(String.fromCharCodes(bytes))) {
      out.add('$name: $what');
    }
  }
  return out;
}

bool forbiddenName(String name) =>
    RegExp(r'(^|/)\.env(?!\.example$)|\.(jks|keystore|pem|p12)$|(^|/)key\.properties$').hasMatch(name);

final _secret = RegExp(
  r'AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|\bsk[-_](live|test|proj|ant)[A-Za-z0-9_-]{10,}|'
  r'sb_secret_\w{8,}|postgres(ql)?://[^\s:/]+:[^\s@]+@(?!127\.0\.0\.1|localhost)|'
  r'AIza[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}|BEGIN [A-Z ]*PRIVATE KEY',
);
final _path = RegExp(r'\b[a-zA-Z]:[\\/]+(users|porgraming|projects)[\\/]|/(home|users)/[a-z]+/', caseSensitive: false);

List<String> problemsIn(String text) => [
  if (_secret.hasMatch(text)) 'looks like it holds a secret',
  if (_path.hasMatch(text)) 'holds a path from someone\'s computer',
];
