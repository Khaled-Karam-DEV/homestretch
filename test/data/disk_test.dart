import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/files_io.dart';
import 'package:homestretch/data/keep.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:path/path.dart';

import '../rules/world.dart';

/// What the driver is told is saved must be in the file, not only in memory.
void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('homestretch');
    file = File(join(dir.path, 'van.db'));
  });
  Future<Keep> open() => Keep.open(files, file.path, disk: FileDisk(file.path), user: 'ife');
  Future<void> lock(bool on) async => Platform.isWindows
      ? await Process.run('attrib', [if (on) '+R' else '-R', file.path])
      : await Process.run('chmod', [if (on) '444' else '644', file.path]);
  tearDown(() async {
    if (file.existsSync()) await lock(false);
    dir.deleteSync(recursive: true);
  });

  test('a phone that writes nothing down says so, and the act can be done again', () async {
    final keep = await open();
    await keep.add(Kept(aDelivery('1'), by: 'ife'));
    await lock(true);
    await expectLater(keep.add(Kept(aDelivery('2'), by: 'ife')), throwsA(isA<NotKept>()));
    expect([for (final k in await keep.acts()) k.act.about], ['1']);
    await lock(false);
    await keep.add(Kept(aDelivery('2'), by: 'ife'));
    await keep.close();
    final again = await open();
    expect([for (final k in await again.acts()) k.act.about], ['1', '2']);
    await again.close();
  });

  test('half a line from a full disk does not take the next act with it', () async {
    final keep = await open();
    await keep.add(Kept(aDelivery('1'), by: 'ife'));
    file.writeAsStringSync('{"key":9,"store":"acts","value":{"id":"ha', mode: FileMode.append);
    await keep.add(Kept(aDelivery('2'), by: 'ife'));
    await keep.close();
    final again = await open();
    expect([for (final k in await again.acts()) k.act.about], ['1', '2']);
    await again.close();
  });

  test('with no room even to tidy up it does not open, and opens again once there is room', () async {
    final w = LedgerWorld(), ife = await w.driver('Ife');
    var keep = await open();
    await keep.add(Kept(aDelivery('1'), by: 'ife'));
    await keep.saveLoad(await w.load(ife));
    await keep.close();
    final round = file.readAsLinesSync().lastWhere((l) => l.contains('"load"'));
    file.writeAsStringSync('$round\n' * 40, mode: FileMode.append); // old lines, enough to be tidied away
    // The store writes a new file beside the old one. Here it cannot.
    final beside = Directory(join(dir.path, '~van.db'))..createSync();
    File(join(beside.path, 'x')).writeAsStringSync('x');
    await expectLater(open(), throwsA(anything));
    beside.deleteSync(recursive: true);
    keep = await open();
    expect((await keep.acts()).single.act.about, '1');
    await keep.close();
  });

  test('another account finds what waits, but not the round', () async {
    var keep = await open();
    final w = LedgerWorld(), ife = await w.driver('Ife'), a = anOrder();
    await w.act(boss, a);
    expect(await w.act(boss, HandOut(a.order, ife)), isNull);
    await keep.saveLoad(await w.load(ife));
    final k = Kept(aDelivery(a.order), by: 'ife');
    await keep.add(k);
    await keep.refuse(k, Refusal.wrongCash);
    await keep.close();
    keep = await open();
    expect(await keep.load(), isNotNull);
    await keep.close();
    keep = await Keep.open(files, file.path, disk: FileDisk(file.path), user: 'tomasz');
    expect(await keep.load(), isNull);
    expect((await keep.acts()).single.refused, Refusal.wrongCash);
    await keep.close();
  });
}
