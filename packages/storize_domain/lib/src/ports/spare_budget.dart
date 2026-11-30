/// Whether the request budget has room for optional work (FR-84).
///
/// Optional passes (the profile history) ask before they send a request and
/// stay silent when the answer is no, so the interactive reserve and the
/// carry-over of unfinished checks are not eaten.
// ignore: one_member_abstracts, a port that tests replace.
abstract interface class SpareBudget {
  /// True when a governed request fits and the reserve stays untouched, and
  /// Instagram is not paused.
  Future<bool> hasSpare();
}
