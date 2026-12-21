import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _cream = Color(0xFFFFFCF5);
const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _muted = Color(0xFF596451);
const _gold = Color(0xFFFFD85C);

typedef SlidingTab = ({String label, IconData icon});

/// Bottom tab bar whose gold highlight slides to the selected tab, like the
/// iOS tab bar. Follows Apple's tab bar guidance: every tab stays tappable,
/// labels sit under icons, the motion is short, and it is skipped when the
/// system asks for reduced motion.
class SlidingTabBar extends StatelessWidget {
  const SlidingTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    required this.keyPrefix,
  });

  final List<SlidingTab> tabs;
  final int selected;
  final ValueChanged<int> onSelected;

  /// Each tab gets the key `$keyPrefix-tab-<label>`.
  final String keyPrefix;

  static const _duration = Duration(milliseconds: 280);
  static const _pillHeight = 37.0;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.of(context).disableAnimations
        ? Duration.zero
        : _duration;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        decoration: BoxDecoration(
          color: _cream,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(color: _ink, width: .8),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = constraints.maxWidth / tabs.length;
            final pillWidth = (slot - 4).clamp(0.0, 58.0);
            return Stack(
              children: [
                // The highlight sits behind the selected icon and slides
                // between tabs.
                AnimatedPositioned(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  left: slot * selected + (slot - pillWidth) / 2,
                  top: 3,
                  width: pillWidth,
                  height: _pillHeight,
                  child: DecoratedBox(
                    key: ValueKey('$keyPrefix-tab-highlight'),
                    decoration: BoxDecoration(
                      color: _gold,
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (final (index, tab) in tabs.indexed)
                      Expanded(
                        child: Semantics(
                          selected: index == selected,
                          button: true,
                          child: InkWell(
                            key: ValueKey('$keyPrefix-tab-${tab.label}'),
                            onTap: () {
                              if (index != selected) {
                                HapticFeedback.selectionClick();
                              }
                              onSelected(index);
                            },
                            borderRadius: BorderRadius.circular(18),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    height: _pillHeight,
                                    child: Center(
                                      child: TweenAnimationBuilder<Color?>(
                                        duration: duration,
                                        tween: ColorTween(
                                          end: index == selected
                                              ? _green
                                              : _muted,
                                        ),
                                        builder: (_, color, _) => Icon(
                                          tab.icon,
                                          size: 25,
                                          color: color,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  // Shrinks a long label ("Universities") to
                                  // its own slot instead of wrapping.
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      tab.label,
                                      maxLines: 1,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: index == selected
                                            ? _ink
                                            : _muted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Shown in a tab whose section is not built yet, so the tab still works
/// and explains why it is empty.
class ComingSoonTab extends StatelessWidget {
  const ComingSoonTab({
    super.key,
    required this.title,
    required this.icon,
    required this.message,
  });

  final String title, message;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _cream,
    appBar: AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: _cream,
      surfaceTintColor: Colors.transparent,
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
      ),
    ),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: _muted),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.45, color: _muted),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Two or more options with a gold thumb that slides to the selected one,
/// like the iOS segmented control. Used for switching views inside a page.
class SlidingSegmentedControl extends StatelessWidget {
  const SlidingSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelected,
  });

  final List<SlidingTab> segments;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.of(context).disableAnimations
        ? Duration.zero
        : SlidingTabBar._duration;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFCBD2BE)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slot = constraints.maxWidth / segments.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: duration,
                curve: Curves.easeOutCubic,
                left: slot * selected,
                top: 0,
                bottom: 0,
                width: slot,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _gold,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (index, segment) in segments.indexed)
                    Expanded(
                      child: Semantics(
                        selected: index == selected,
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (index != selected) {
                              HapticFeedback.selectionClick();
                            }
                            onSelected(index);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 6,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  segment.icon,
                                  size: 20,
                                  color: index == selected ? _green : _muted,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    segment.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: index == selected ? _ink : _muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
