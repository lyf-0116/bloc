import 'dart:collection';

import 'package:bloc/bloc.dart';

part 'change_stack.dart';
part 'replay_bloc.dart';

/// {@template replay_cubit}
/// A specialized [Cubit] which supports `undo` and `redo` operations.
///
/// [ReplayCubit] accepts an optional `limit` which determines
/// the max size of the history.
///
/// A custom [ReplayCubit] can be created by extending [ReplayCubit].
///
/// ```dart
/// class CounterCubit extends ReplayCubit<int> {
///   CounterCubit() : super(0);
///
///   void increment() => emit(state + 1);
/// }
/// ```
///
/// Then the built-in `undo` and `redo` operations can be used.
///
/// ```dart
/// final cubit = CounterCubit();
///
/// cubit.increment();
/// print(cubit.state); // 1
///
/// cubit.undo();
/// print(cubit.state); // 0
///
/// cubit.redo();
/// print(cubit.state); // 1
/// ```
///
/// The undo/redo history can be destroyed at any time by calling `clear`.
///
/// See also:
///
/// * [Cubit] for information about the [ReplayCubit] superclass.
///
/// {@endtemplate}
abstract class ReplayCubit<State> extends Cubit<State>
    with ReplayCubitMixin<State> {
  /// {@macro replay_cubit}
  ReplayCubit(super._state, {int? limit}) {
    if (limit != null) {
      this.limit = limit;
    }
  }
}

/// A mixin which enables `undo` and `redo` operations
/// for [Cubit] classes.
mixin ReplayCubitMixin<State> on Cubit<State> {
  late final _changeStack = _ChangeStack<State>(
    shouldReplay: shouldReplay,
    isTransientState: isTransientState,
  );

  /// Sets the internal `undo`/`redo` size limit.
  /// By default there is no limit.
  set limit(int limit) => _changeStack.limit = limit;

  @override
  void emit(State state) {
    if (!isClosed && state != this.state) {
      _changeStack.add(
        _Change<State>(
          this.state,
          state,
          () => super.emit(state),
          (val) => super.emit(val),
        ),
      );
    }
    super.emit(state);
  }

  /// Undo the last change.
  void undo() => _changeStack.undo();

  /// Redo the previous change.
  void redo() => _changeStack.redo();

  /// Checks whether the undo/redo stack is empty.
  bool get canUndo => _changeStack.canUndo;

  /// Checks whether the undo/redo stack is at the current change.
  bool get canRedo => _changeStack.canRedo;

  /// The number of undo steps currently available.
  ///
  /// A coalesced gesture group counts as one step. States skipped by
  /// [shouldReplay] at undo time do not contribute to this count.
  int get undoCount => _changeStack.undoCount;

  /// The number of redo steps currently available.
  ///
  /// A coalesced gesture group counts as one step. States skipped by
  /// [shouldReplay] at redo time do not contribute to this count.
  int get redoCount => _changeStack.redoCount;

  /// Begins one logical edit or continuous gesture group.
  ///
  /// Every state emitted before [endHistoryGroup] is merged into a single
  /// undo/redo step. [groupKey] is optional context such as the parameter
  /// being edited; each call still creates a distinct group boundary.
  String beginHistoryGroup([Object? groupKey]) =>
      _changeStack.beginGroup(groupKey);

  /// Ends the group started by [beginHistoryGroup].
  ///
  /// When [groupId] is omitted, the active group is closed. A mismatched
  /// [groupId] is ignored so an older group cannot close a newer one.
  void endHistoryGroup([String? groupId]) => _changeStack.endGroup(groupId);

  /// Clear undo/redo history.
  void clearHistory() => _changeStack.clear();

  /// Checks whether the given state should be replayed from the undo/redo stack.
  ///
  /// This is called at the time the state is being restored.
  /// By default [shouldReplay] always returns `true`.
  bool shouldReplay(State state) => true;

  /// Whether [state] is a temporary synchronization state, such as a
  /// skeleton placeholder, that must not occupy undo or redo history.
  ///
  /// Temporary states are still broadcast to listeners. The next durable
  /// state is anchored to the last durable state before the temporary
  /// sequence, so undo does not stop on the placeholder.
  bool isTransientState(State state) => false;
}
