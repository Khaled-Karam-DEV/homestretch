import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

final DatabaseFactory files = databaseFactoryIo;
Future<String> place(String name) async => join((await getApplicationSupportDirectory()).path, name);
