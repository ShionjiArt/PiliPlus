/// How a video opens once the page has new play URLs for it. The page can only
/// open it then, and what the user does meanwhile still counts:
/// `PlPlayerController`'s play, pause and seekTo change [play] and [position].
class SourceStart {
  SourceStart({required this.play, this.position, this.held = false});

  bool play;
  Duration? position;

  /// The player still has an older video, maybe another page's, which must not
  /// play meanwhile. See `PlPlayerController.holdSource`.
  final bool held;

  /// Something newer opens a video itself.
  bool cancelled = false;
}

/// Asks the page for new play URLs, as the current ones stop working after a
/// while. Null if they have not expired, or were just replaced: then handle
/// the failure as usual.
///
/// Completes with true once the page has opened the video again with new URLs,
/// as [start] says by then, or when something newer replaces it. False if
/// there are no new URLs.
typedef SourceRenewer = Future<bool>? Function(SourceStart start);
