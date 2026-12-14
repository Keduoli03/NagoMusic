import 'package:flutter/widgets.dart';
import 'package:signals_flutter/signals_flutter.dart';

/// SignalStatefulWidget tracks reads. The state owns these local signals.
mixin OwnedSignalsMixin<T extends StatefulWidget> on State<T> {
  final _disposers = <VoidCallback>[];

  FlutterSignal<V> createSignal<V>(V initial) {
    final value = signal<V>(initial);
    _disposers.add(value.dispose);
    return value;
  }

  @override
  void dispose() {
    for (final disposeSignal in _disposers) {
      disposeSignal();
    }
    super.dispose();
  }
}
