/// Asks the page for new play URLs, as the current ones stop working after a
/// while. Null if they have not expired, or were just replaced: then handle
/// the failure as usual.
///
/// Completes with true once the page has opened the video again with new URLs
/// (at [position], playing if [resume]), or when something newer replaces it.
/// False if there are no new URLs.
typedef SourceRenewer = Future<bool>? Function({
  required Duration position,
  required bool resume,
});
