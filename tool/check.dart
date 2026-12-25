// The same checks here and on GitHub:  dart run tool/check.dart [part ...]
// Parts: format analyze test guard web apk. No part means all of them but apk.
import 'dart:io';

const parts = {
  'format': ['dart', 'format', '--output=none', '--set-exit-if-changed', 'lib', 'test', 'tool'],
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
    } else {
      final command = parts[part];
      if (command == null) {
        stderr.writeln('Unknown part "$part"');
        exit(64);
      }
      final p = await Process.start(
        command.first,
        command.skip(1).toList(),
        runInShell: true,
        mode: ProcessStartMode.inheritStdio,
      );
      code = await p.exitCode;
    }
    if (code != 0) failed.add(part);
  }
  if (failed.isNotEmpty) {
    stderr.writeln('\nFailed: ${failed.join(', ')}');
    exit(1);
  }
  stdout.writeln('\nAll good: ${wanted.join(', ')}');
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
