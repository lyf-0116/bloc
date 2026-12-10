part of 'replay_cubit.dart';

typedef _Predicate<T> = bool Function(T);

class _ChangeStack<T> {
  _ChangeStack({
    required this._shouldReplay,
    _Predicate<T>? isTransientState,
    this._limit,
  }) : _isTransientState = isTransientState ?? ((T state) => false);

  final Queue<_HistoryEntry<T>> _history = ListQueue<_HistoryEntry<T>>();
  final Queue<_HistoryEntry<T>> _redos = ListQueue<_HistoryEntry<T>>();
  final _Predicate<T> _shouldReplay;
  final _Predicate<T> _isTransientState;

  int? _limit;
  int? get limit => _limit;

  set limit(int? value) {
    _limit = value;
    _trimHistory();
  }

  String? _activeGroupId;
  int _groupSequence = 0;
  Object? _transientAnchor;

  bool get canUndo => undoCount > 0;

  bool get canRedo => redoCount > 0;

  int get undoCount =>
      _history.where((entry) => _shouldReplay(entry.change._oldValue)).length;

  int get redoCount =>
      _redos.where((entry) => _shouldReplay(entry.change._newValue)).length;

  String beginGroup([Object? groupKey]) {
    final groupId = groupKey == null
        ? 'replay-group-${++_groupSequence}'
        : '$groupKey-${++_groupSequence}';
    _activeGroupId = groupId;
    return groupId;
  }

  void endGroup([String? groupId]) {
    if (groupId == null || groupId == _activeGroupId) {
      _activeGroupId = null;
    }
  }

  void add(_Change<T> change, {String? groupId}) {
    if (limit != null && limit == 0) return;

    if (_isTransientState(change._newValue)) {
      _rememberTransientAnchor(change._oldValue);
      return;
    }

    final recordedChange = _resolveTransientAnchor(change);
    final effectiveGroupId = groupId ?? _activeGroupId;

    if (effectiveGroupId != null && _history.isNotEmpty) {
      final lastEntry = _history.last;
      if (lastEntry.groupId == effectiveGroupId) {
        lastEntry.merge(recordedChange);
        _redos.clear();
        _trimHistory();
        return;
      }
    }

    _history.addLast(
      _HistoryEntry<T>(recordedChange, groupId: effectiveGroupId),
    );
    _redos.clear();
    _trimHistory();
  }

  void clear() {
    _history.clear();
    _redos.clear();
    _activeGroupId = null;
    _transientAnchor = null;
  }

  void redo() {
    if (!canRedo) return;

    _HistoryEntry<T> entry;
    do {
      entry = _redos.removeFirst();
      _history.addLast(entry);
    } while (!_shouldReplay(entry.change._newValue));

    _trimHistory();
    entry.change.execute();
  }

  void undo() {
    if (!canUndo) return;

    _HistoryEntry<T> entry;
    do {
      entry = _history.removeLast();
      _redos.addFirst(entry);
    } while (!_shouldReplay(entry.change._oldValue));

    entry.change.undo();
  }

  void _rememberTransientAnchor(T previousState) {
    if (_transientAnchor == null && !_isTransientState(previousState)) {
      _transientAnchor = previousState;
    }
  }

  _Change<T> _resolveTransientAnchor(_Change<T> change) {
    final anchor = _transientAnchor;
    if (anchor == null) return change;

    _transientAnchor = null;
    return _Change<T>(
      anchor as T,
      change._newValue,
      change._execute,
      change._undo,
    );
  }

  void _trimHistory() {
    final limit = this.limit;
    if (limit == null || limit < 0) return;

    while (_history.length > limit) {
      _history.removeFirst();
    }
  }
}

class _HistoryEntry<T> {
  _HistoryEntry(this.change, {this.groupId});

  _Change<T> change;
  final String? groupId;
  _Change<T>? _groupStart;

  void merge(_Change<T> nextChange) {
    final groupStart = _groupStart ?? change;
    _groupStart = groupStart;

    change = _Change<T>(
      groupStart._oldValue,
      nextChange._newValue,
      nextChange._execute,
      groupStart._undo,
    );
  }
}

class _Change<T> {
  _Change(
    this._oldValue,
    this._newValue,
    this._execute,
    this._undo,
  );

  final T _oldValue;
  final T _newValue;
  final void Function() _execute;
  final void Function(T oldValue) _undo;

  void execute() => _execute();
  void undo() => _undo(_oldValue);
}
