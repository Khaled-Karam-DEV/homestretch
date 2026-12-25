import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/ledger.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:homestretch/ui/customer_view.dart';
import 'package:homestretch/ui/look.dart';
import 'package:homestretch/ui/parts.dart';
import 'package:homestretch/ui/shop_view.dart';
import 'package:homestretch/ui/street_painter.dart';

import '../rules/world.dart';
import '../town.dart';

/// A shop's server that a test can cut off, shut, or let forget its answers.
class _Shop implements ShopDepot {
  _Shop(this.ledger);
  final Ledger ledger;
  bool links = false, cut = false, shut = false, kept = true, loseAnswers = false;
  String code = 'OLDPAPER';
  int asked = 0;
  final heard = <Act>[], firstCodes = <String?>[], before = <DateTime?>[];
  List<Board> old = [];
  @override
  Stream<void> get news => const Stream.empty();
  void _may() {
    if (cut) throw const Unreachable();
    if (shut) throw const ShutOut();
  }

  @override
  Future<Board> board() async {
    asked++;
    _may();
    final b = ledger.board();
    return Board(shop: b.shop, drivers: b.drivers, rounds: b.rounds, orders: b.orders, codeKept: kept);
  }

  @override
  Future<Refusal?> act(Act a) async {
    _may();
    heard.add(a);
    final no = ledger.act(Ledger.owner, a);
    if (loseAnswers) throw const Unreachable();
    return no;
  }

  @override
  Future<Board> earlier([DateTime? last]) async {
    _may();
    before.add(last);
    return old.removeAt(0);
  }

  @override
  Future<(String?, Refusal?)> firstCode({String? paper}) async {
    firstCodes.add(paper);
    _may();
    if (paper == null) {
      code = 'ABCDEFGHJKMNPQRSTUVW';
      if (loseAnswers) throw const Unreachable();
      return (code, null);
    }
    if (paper != code) return (null, Refusal.badCode);
    kept = true;
    return (null, null);
  }

  @override
  Future<Uint8List?> photo(String order) async => ledger.photo(order);
  @override
  Future<(String?, Refusal?)> invite(String name, {String? driver}) async => (null, Refusal.notAllowed);
  @override
  Future<(String?, Refusal?)> newCode() async => (null, Refusal.notAllowed);
  @override
  String? link(Order o) => links ? 'https://x.test/#/t/${o.token}' : null;
}

class _Customer implements CustomerDepot {
  _Customer(this.ledger, this.token);
  final Ledger ledger;
  final String token;
  bool cut = false;
  @override
  Stream<void> get news => const Stream.empty();
  @override
  Future<Tracking?> track() async => cut ? throw const Unreachable() : ledger.track(token);
  @override
  Future<Uint8List?> photo() async => ledger.trackPhoto(token);
}

void main() {
  final paths = TownPaths(kinsale), ife = Driver(newId(), 'Ife Adeyemi');
  const credit = '© OpenStreetMap contributors';
  late Ledger ledger;
  late _Shop shop;
  var codes = 0, later = Duration.zero;

  setUp(() {
    codes = 0;
    later = Duration.zero;
    ledger = Ledger(shopName: 'Nettle & Pike', home: shopHome, now: () => DateTime.now().add(later))..addDriver(ife);
    shop = _Shop(ledger);
  });

  Future<void> show(WidgetTester t, Widget w) async {
    t.view
      ..physicalSize = const Size(393, 852)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: homestretchTheme,
        home: Scaffold(body: w),
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
  }

  Widget page() => ShopView(town: kinsale, paths: paths, depot: shop, onCode: () => codes++);
  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  String out({int cash = 0}) {
    final a = anOrder(cash: cash);
    expect(ledger.act(boss, a), isNull);
    expect(ledger.act(boss, HandOut(a.order, ife.id)), isNull);
    expect(ledger.act(ife.id, SetOff(ledger.load(ife.id).round!.id)), isNull);
    return a.order;
  }

  testWidgets('no answer is said, before the first one and after it, and it asks again by itself', (t) async {
    shop.cut = true;
    await show(t, page());
    expect(find.text('No answer from the server'), findsOneWidget);
    shop.cut = false;
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    expect(find.text('Nettle & Pike'), findsWidgets);
    expect(find.text(credit), findsOneWidget);
    shop.cut = true;
    final n = shop.asked;
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    expect(shop.asked, n + 1);
    expect(find.textContaining('No answer from the server. This is from'), findsOneWidget);
  });

  testWidgets('a phone that is out sees no shop, only the way back in', (t) async {
    await show(t, page());
    shop.shut = true;
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    expect(find.text('This phone does not belong to the shop'), findsOneWidget);
    expect(find.text('Nettle & Pike'), findsNothing);
    await press(t, find.text('I have a code'));
    expect(codes, 1);
  });

  testWidgets('a first code that is on paper already is not made worthless', (t) async {
    shop.kept = false;
    await show(t, page());
    await press(t, find.text('Sort it out'));
    expect(shop.firstCodes, isEmpty, reason: 'looking makes no new code');
    await t.enterText(find.byType(TextField), 'OLDPAPER');
    shop.cut = true;
    await press(t, find.text('Check my paper'));
    expect(find.textContaining('No answer'), findsWidgets, reason: 'a lost answer is said, and the page stays');
    shop.cut = false;
    await press(t, find.text('Check my paper'));
    expect(shop.firstCodes, ['OLDPAPER', 'OLDPAPER']);
    expect(find.text('Sort it out'), findsNothing);
  });

  testWidgets('a paper code that died with a lost answer is not taken for the right one', (t) async {
    shop.kept = false;
    await show(t, page());
    await press(t, find.text('Sort it out'));
    shop.loseAnswers = true;
    await press(t, find.text('Show me a new one'));
    shop.loseAnswers = false;
    await t.enterText(find.byType(TextField), 'OLDPAPER');
    await press(t, find.text('Check my paper'));
    expect(find.textContaining('not the code that works now'), findsOneWidget);
    expect(shop.kept, isFalse);
    await press(t, find.text('Show me a new one'));
    await press(t, find.text('I wrote it down'));
    expect(shop.kept, isTrue);
  });

  testWidgets('a new first code says that the older one is dead, and stays until the shop knows it is written', (
    t,
  ) async {
    shop.kept = false;
    await show(t, page());
    await press(t, find.text('Sort it out'));
    expect(find.textContaining('an older one stops working'), findsOneWidget);
    await press(t, find.text('Show me a new one'));
    expect(find.text('ABCDE FGHJK MNPQR STUVW'), findsOneWidget);
    expect(find.textContaining('cross out any older one'), findsOneWidget);
    shop.cut = true;
    await press(t, find.text('I wrote it down'));
    expect(find.text('ABCDE FGHJK MNPQR STUVW'), findsOneWidget);
    shop.cut = false;
    await press(t, find.text('I wrote it down'));
    expect(find.text('ABCDE FGHJK MNPQR STUVW'), findsNothing);
    expect(shop.kept, isTrue);
  });

  testWidgets('a new order whose yes got lost is sent as the same one, and is there once', (t) async {
    await show(t, page());
    await press(t, find.text('Add an order'));
    expect(find.text(credit), findsOneWidget);
    Future<void> write(String label, String words) =>
        t.enterText(find.widgetWithText(TextFormField, label, skipOffstage: false).first, words);
    await write('Customer', 'Mary');
    await write('Street and house', 'Pearse Street');
    await write('What is in it', 'Bread');
    await t.pump();
    shop.loseAnswers = true;
    await press(t, find.text('Put it on the shelf'));
    expect(find.text('New order'), findsOneWidget);
    shop.loseAnswers = false;
    await t.pump(const Duration(seconds: 5)); // the message goes away
    await t.pump(const Duration(seconds: 1));
    await press(t, find.text('Put it on the shelf'));
    expect(shop.heard, hasLength(2));
    expect(shop.heard.first.id, shop.heard.last.id);
    expect(ledger.board().orders, hasLength(1));
    expect(find.text('New order'), findsNothing);
  });

  testWidgets('a round from last week opens with its cash and its photo, older ones on asking', (t) async {
    final o = out(cash: 700);
    ledger.act(ife.id, aDelivery(o, cash: 700));
    final b = ledger.board(), end = DateTime(2026, 12, 18, 11, 5);
    Board of(int n) => Board(
      shop: b.shop,
      drivers: const [],
      orders: b.orders,
      rounds: [
        // Two of them on the first day.
        for (var i = 0; i < n; i++) b.rounds.single.copy(finishedAt: end.subtract(Duration(days: max(0, i - 1)))),
      ],
    );
    shop.old = [of(20), of(1)];
    await show(t, page());
    await press(t, find.text('Earlier rounds'));
    expect(find.text('Friday 18 December'), findsOneWidget);
    expect(find.text('Thursday 17 December', skipOffstage: false), findsOneWidget);
    expect(find.text('€7.00 in cash'), findsWidgets);
    expect(find.text('Last door at 11:05, 1 delivered'), findsWidgets);
    await press(t, find.text('Oonagh Breen').first);
    expect(find.byType(FetchedPhoto), findsOneWidget);
    Navigator.of(t.element(find.byType(FetchedPhoto))).pop();
    await t.pump(const Duration(seconds: 1));
    await t.scrollUntilVisible(
      find.text('Show older ones'),
      600,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      maxScrolls: 80,
    );
    await press(t, find.text('Show older ones'));
    expect(shop.before, [null, end.subtract(const Duration(days: 18))]);
    expect(find.text('Show older ones'), findsNothing);
  });

  testWidgets('a link is offered only while it opens', (t) async {
    final o = out(), start = later;
    ledger.act(ife.id, aDelivery(o));
    final b = ledger.board();
    shop.links = true;
    for (final (days, there) in [(29, true), (31, false)]) {
      later = start + Duration(days: days);
      shop.old = [Board(shop: ledger.board().shop, drivers: const [], rounds: b.rounds, orders: b.orders)];
      await show(t, page());
      await press(t, find.text('Earlier rounds'));
      await press(t, find.text('Oonagh Breen').first);
      expect(find.byType(FetchedPhoto), findsOneWidget);
      expect(find.text('Copy the customer’s link'), there ? findsOneWidget : findsNothing, reason: '$days days');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no earlier rounds, and no answer about them', (t) async {
    shop.old = [Board(shop: ledger.board().shop, drivers: const [], rounds: const [], orders: const [])];
    await show(t, page());
    shop.cut = true;
    await press(t, find.text('Earlier rounds'));
    expect(find.text('No answer from the server.'), findsOneWidget);
    shop.cut = false;
    await press(t, find.text('Try again'));
    expect(find.textContaining('None yet'), findsOneWidget);
  });

  testWidgets('a van that went quiet is not shown as if it were there now', (t) async {
    out();
    ledger.reportPlace(ife.id, shopHome);
    await show(t, page());
    expect(find.text('0 of 1 done'), findsOneWidget);
    later = const Duration(minutes: 2);
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    expect(find.textContaining('0 of 1 done. No word since'), findsOneWidget);
  });

  testWidgets('the shop is told only what is known of a parcel that did not get there', (t) async {
    final o = out();
    ledger.act(ife.id, BringBack(o, Reason.refused));
    await show(t, page());
    expect(find.text('Not delivered: they didn’t want it'), findsOneWidget);
    await press(t, find.text('Oonagh Breen'));
    expect(find.textContaining('If the van is still out, the parcel is in it.'), findsOneWidget);
  });

  testWidgets('the credit leads to the licence', (t) async {
    await show(t, page());
    await press(t, find.text(credit));
    expect(find.text('openstreetmap.org/copyright'), findsOneWidget);
    expect(find.text('Licences in this app'), findsOneWidget);
  });

  group('the customer', () {
    late _Customer customer;
    late String order;
    Future<void> open(WidgetTester t, {bool cut = false}) async {
      order = out(cash: 1250);
      customer = _Customer(ledger, ledger.board().orders.single.token!)..cut = cut;
      await show(t, CustomerView(town: kinsale, paths: paths, depot: customer));
    }

    testWidgets('is told what to have ready, and at the end sees the photo', (t) async {
      await open(t);
      expect(find.text('You’re next'), findsOneWidget);
      expect(find.text('Have €12.50 ready, please.'), findsOneWidget);
      expect(find.text(credit), findsOneWidget);
      expect(find.byType(PhotoBox), findsNothing);
      ledger.act(ife.id, aDelivery(order, cash: 1250));
      await t.pump(const Duration(seconds: 15));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('It’s at your door'), findsOneWidget);
      expect(find.byType(PhotoBox), findsOneWidget);
      expect(find.textContaining('ready, please'), findsNothing);
    });

    testWidgets('reads about themselves in their own words, and never that the shop has it when it does not', (
      t,
    ) async {
      await open(t);
      ledger.act(ife.id, BringBack(order, Reason.refused));
      await t.pump(const Duration(seconds: 15));
      await t.pump();
      expect(find.text('Not delivered'), findsOneWidget);
      expect(find.text('It was not taken at the door. Nettle & Pike will be in touch.'), findsOneWidget);
    });

    testWidgets('without an answer is told so, and keeps what was there', (t) async {
      await open(t, cut: true);
      expect(find.text('No answer yet'), findsOneWidget);
      customer.cut = false;
      await press(t, find.text('Try again'));
      expect(find.text('You’re next'), findsOneWidget);
      customer.cut = true;
      await t.pump(const Duration(seconds: 15));
      await t.pump();
      expect(find.textContaining('No answer right now. This is from'), findsOneWidget);
      expect(find.text('You’re next'), findsOneWidget);
    });
  });
}
