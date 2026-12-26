part of 'guide_view.dart';

class _HandheldGuideNoMatches extends StatelessWidget {
  const _HandheldGuideNoMatches({
    required this.controller,
    required this.searchQuery,
    required this.onClearSearch,
    required this.focusNode,
  });

  final GuideController controller;
  final String searchQuery;
  final VoidCallback? onClearSearch;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final filter = controller.selectedChannelFilter;
    final filtered = filter.key != ChannelFilter.all;
    final search = onClearSearch == null ? '' : ' match "$searchQuery"';
    final scope = filtered ? ' in ${filter.label}' : '';
    final buttonStyle = TextButton.styleFrom(
      minimumSize: Size.square(LineupCanvas.minimumTouchExtentOf(context)),
      visualDensity: VisualDensity.standard,
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HandheldWordText(
              'No channels$search$scope',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onClearSearch != null)
                  TextButton(
                    key: const Key('guide-clear-search-results'),
                    focusNode: focusNode,
                    onPressed: onClearSearch,
                    style: buttonStyle,
                    child: const Text('Clear search'),
                  ),
                if (filtered)
                  TextButton(
                    onPressed: () =>
                        controller.setChannelFilter(ChannelFilter.all),
                    style: buttonStyle,
                    child: const Text('Clear filter'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
