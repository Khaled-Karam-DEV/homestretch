import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

import 'keep.dart';

final DatabaseFactory files = databaseFactoryIo;
Future<String> place(String name) async => join((await getApplicationSupportDirectory()).path, name);
Disk? diskAt(String path) => FileDisk(path);

/// The store says nothing when the phone is full: it keeps the act in memory
/// and carries on. So what matters is read back from the file itself.
class FileDisk implements Disk {
  FileDisk(this.path);
  final String path;

  @override
  Future<void> mend() async {
    try {
      final f = File(path);
      if (!f.existsSync()) return;
      final raf = await f.open(mode: FileMode.append);
      try {
        final n = await raf.length();
        if (n == 0) return;
        final end = await f.openRead(n - 1).first;
        // Half a line, from a write that was cut off, would swallow the next one.
        if (end.last != 10) await raf.writeByte(10);
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      // Asked again by [holds].
    }
  }

  @override
  Future<bool> holds(String id) async {
    try {
      final f = File(path), raf = await f.open(mode: FileMode.append);
      try {
        await raf.flush(); // off the phone's memory and onto its disk
      } finally {
        await raf.close();
      }
      await for (final line
          in f.openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
        if (!line.contains(id)) continue;
        try {
          if (jsonDecode(line) case {'value': {'id': final Object? it}} when it == id) return true;
        } on FormatException {
          // Half a line.
        }
      }
    } on FileSystemException {
      // Full, or not ours to write.
    }
    return false;
  }
}
