/// Why something was not done. The codes are the database's own (see the
/// migration); a test asks for words for every one of them.
enum Refusal {
  noProof('no_proof', 'That photo could not be used. Take it again.'),
  alreadyOut('already_out', 'A driver already has this order.'),
  alreadyDone('already_done', 'This was already finished.'),
  notYours('not_yours', 'This order is not in your van any more.'),
  notOut('not_out', 'This order is on the shelf, not in a van.'),
  notStarted('not_started', 'Set off first.'),
  driverLeft('driver_left', 'The van has already left.'),
  vanFull('van_full', 'This van is full. 40 orders is the most.'),
  wrongCash('wrong_cash', 'The cash does not match this order.'),
  changed('changed', 'The round changed meanwhile. Look at it again.'),
  stillOut('still_out', 'This driver still has a round.'),
  notFound('not_found', 'This is not here any more.'),
  badInput('bad_input', 'Something in the form is not right.'),
  notAllowed('not_allowed', 'You can’t do that from this phone.'),
  alreadyIn('already_in', 'This phone already belongs to a shop.'),
  badCode('bad_code', 'That code does not work. Ask for a new one.'),
  wait('wait', 'Too many tries. Wait an hour.'),
  tooMany('too_many', 'That is more than one shop can have at once. Finish some first, or try again tomorrow.'),
  nameTaken(
    'name_taken',
    'A driver with that name is here already. For their new phone, use “New phone”. For somebody else, add a letter.',
  ),
  notFirst(
    'not_first',
    'Only the phone that opened the shop can do that. If it is lost or stolen, use the code you wrote down when the shop opened.',
  ),
  nobody('nobody', 'This phone does not belong to a shop yet.');

  const Refusal(this.code, this.words);
  final String code, words;

  static Refusal? of(Object? code) {
    for (final r in values) {
      if (r.code == code) return r;
    }
    return null;
  }
}
