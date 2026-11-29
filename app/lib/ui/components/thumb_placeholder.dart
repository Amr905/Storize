import 'package:material_ui/material_ui.dart';

/// What a media item looks like before it has a picture (T-062).
enum ThumbPlaceholderKind {
  /// A photo.
  photo,

  /// A video.
  video,

  /// A carousel post.
  carousel,
}

/// A tonal tile with a photo, video or carousel icon, shown while a
/// thumbnail is missing or cannot be shown. Decorative: the owner of the
/// tile carries the spoken label.
class ThumbPlaceholder extends StatelessWidget {
  /// Creates a placeholder.
  const ThumbPlaceholder({
    this.kind = ThumbPlaceholderKind.photo,
    this.iconSize = 28,
    super.key,
  });

  /// Which icon to show.
  final ThumbPlaceholderKind kind;

  /// Icon size in logical pixels.
  final double iconSize;

  /// The icon of [kind].
  static IconData iconFor(ThumbPlaceholderKind kind) => switch (kind) {
    ThumbPlaceholderKind.photo => Icons.photo_outlined,
    ThumbPlaceholderKind.video => Icons.videocam_outlined,
    ThumbPlaceholderKind.carousel => Icons.collections_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: ColoredBox(
        color: scheme.surfaceContainerHigh,
        child: Center(
          child: Icon(
            iconFor(kind),
            size: iconSize,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
