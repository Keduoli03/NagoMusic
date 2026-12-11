import 'dart:async';

import 'package:flutter/material.dart';

import '../common/alphabet_indexer.dart';

class MediaListView extends StatefulWidget {
  final ScrollController controller;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double itemExtent;
  final EdgeInsetsGeometry? padding;
  final bool isLoading;
  final String emptyText;
  final Widget? emptyWidget;
  final Widget? loadingWidget;
  final Widget? floatingButton;
  final double bottomInset;
  final String Function(int index)? indexLabelBuilder;
  final ScrollPhysics? physics;

  const MediaListView({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    required this.itemExtent,
    this.padding,
    this.isLoading = false,
    this.emptyText = '暂无数据',
    this.emptyWidget,
    this.loadingWidget,
    this.floatingButton,
    this.bottomInset = 0,
    this.indexLabelBuilder,
    this.physics,
  });

  @override
  State<MediaListView> createState() => _MediaListViewState();
}

class _MediaListViewState extends State<MediaListView> {
  final ValueNotifier<({String? letter, bool visible})> _indexPreview =
      ValueNotifier((letter: null, visible: false));
  Timer? _indexPreviewTimer;

  @override
  void dispose() {
    _indexPreviewTimer?.cancel();
    _indexPreview.dispose();
    super.dispose();
  }

  void _activateIndexPreview(String letter) {
    _indexPreviewTimer?.cancel();
    final cur = _indexPreview.value;
    if (cur.visible && cur.letter == letter) return;
    _indexPreview.value = (letter: letter, visible: true);
  }

  void _scheduleHideIndexPreview() {
    _indexPreviewTimer?.cancel();
    _indexPreviewTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      final cur = _indexPreview.value;
      if (!cur.visible) return;
      _indexPreview.value = (letter: cur.letter, visible: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return widget.loadingWidget ??
          const Center(child: CircularProgressIndicator());
    }

    if (widget.itemCount == 0) {
      return widget.emptyWidget ?? Center(child: Text(widget.emptyText));
    }

    final padding =
        widget.padding ?? EdgeInsets.only(right: 4, bottom: widget.bottomInset);
    final showIndexBar = widget.indexLabelBuilder != null;

    return Stack(
      children: [
        ListView.builder(
          controller: widget.controller,
          physics: widget.physics,
          itemExtent: widget.itemExtent,
          padding: padding,
          itemCount: widget.itemCount,
          itemBuilder: widget.itemBuilder,
        ),
        if (showIndexBar)
          Positioned(
            right: 36,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.centerRight,
                child: ValueListenableBuilder<({String? letter, bool visible})>(
                  valueListenable: _indexPreview,
                  builder: (context, state, _) {
                    final letter = state.letter;
                    if (letter == null) return const SizedBox.shrink();
                    return IndexPreview(text: letter, visible: state.visible);
                  },
                ),
              ),
            ),
          ),
        if (showIndexBar)
          Positioned(
            right: 2,
            top: 4,
            bottom: 4,
            child: DraggableScrollbar(
              controller: widget.controller,
              itemCount: widget.itemCount,
              itemExtent: widget.itemExtent,
              getLabel: widget.indexLabelBuilder!,
              onIndexChanged: _activateIndexPreview,
              onDragEnd: _scheduleHideIndexPreview,
            ),
          ),
        if (widget.floatingButton != null)
          Positioned(
            right: 24,
            bottom: widget.bottomInset,
            child: widget.floatingButton!,
          ),
      ],
    );
  }
}
