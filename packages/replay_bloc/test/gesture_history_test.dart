import 'dart:async';

import 'package:replay_bloc/replay_bloc.dart';
import 'package:test/test.dart';

import 'cubits/counter_cubit.dart';

class PanelState {
  const PanelState(
    this.volume,
    this.brightness, {
    this.skeleton = false,
  });

  final int volume;
  final int brightness;
  final bool skeleton;

  PanelState withVolume(int value) =>
      PanelState(value, brightness, skeleton: skeleton);

  PanelState withBrightness(int value) =>
      PanelState(volume, value, skeleton: skeleton);

  PanelState withSkeleton({int? volume, int? brightness}) => PanelState(
    volume ?? this.volume,
    brightness ?? this.brightness,
    skeleton: true,
  );
}

class PanelConfigCubit extends ReplayCubit<PanelState> {
  PanelConfigCubit({super.limit, this.replaySkeletons = false})
    : super(const PanelState(20, 40));

  bool replaySkeletons;

  void updateVolume(int value) => emit(state.withVolume(value));

  void updateBrightness(int value) => emit(state.withBrightness(value));

  void showSkeleton({int? volume, int? brightness}) =>
      emit(state.withSkeleton(volume: volume, brightness: brightness));

  void loadReady(int volume, int brightness) =>
      emit(PanelState(volume, brightness));

  @override
  bool isTransientState(PanelState state) => state.skeleton;

  @override
  bool shouldReplay(PanelState state) => replaySkeletons || !state.skeleton;
}

class GestureBloc extends ReplayBloc<ReplayEvent, int> {
  GestureBloc({super.limit}) : super(0);

  void beginGesture() => beginHistoryGroup('slider');

  void frame(int value) => emit(value);

  void endGesture() => endHistoryGroup();
}

void expectPanel(
  PanelState state,
  int volume,
  int brightness, {
  bool skeleton = false,
}) {
  expect(state.volume, volume);
  expect(state.brightness, brightness);
  expect(state.skeleton, skeleton);
}

void main() {
  group('gesture history groups', () {
    test('coalesces every frame of one drag into one step', () async {
      final cubit = PanelConfigCubit();
      final states = <PanelState>[];
      final subscription = cubit.stream.listen(states.add);
      final groupId = cubit.beginHistoryGroup('volume');
      const dragValues = [
        21,
        22,
        22,
        23,
        24,
        25,
        25,
        26,
        27,
        28,
        29,
        30,
      ];

      for (final value in dragValues) {
        cubit.updateVolume(value);
      }
      cubit.endHistoryGroup(groupId);

      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 0);
      expect(cubit.canUndo, isTrue);
      expect(cubit.canRedo, isFalse);

      cubit.undo();
      expectPanel(cubit.state, 20, 40);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 1);
      expect(cubit.canUndo, isFalse);
      expect(cubit.canRedo, isTrue);

      cubit.redo();
      expectPanel(cubit.state, 30, 40);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 0);

      await cubit.close();
      await subscription.cancel();
      expect(states.last.volume, 30);
    });

    test('keeps an interrupted continuation in the same gesture step', () {
      final cubit = PanelConfigCubit();
      final gesture = cubit.beginHistoryGroup('volume-panel-cell');

      for (final value in [21, 22, 23, 24]) {
        cubit.updateVolume(value);
      }
      expect(cubit.state.volume, 24);

      // The pointer pauses at the intermediate value and then continues
      // the same parameter adjustment before the logical gesture closes.
      for (final value in [25, 26, 27, 28, 29, 30]) {
        cubit.updateVolume(value);
      }
      cubit.endHistoryGroup(gesture);

      expect(cubit.undoCount, 1);
      cubit.undo();
      expectPanel(cubit.state, 20, 40);
      expect(cubit.redoCount, 1);

      cubit.redo();
      expectPanel(cubit.state, 30, 40);

      unawaited(cubit.close());
    });

    test('keeps separate discrete edits as separate steps', () {
      final cubit = PanelConfigCubit();

      cubit
        ..updateVolume(21)
        ..updateVolume(22)
        ..updateVolume(23);

      expect(cubit.undoCount, 3);

      cubit.undo();
      expectPanel(cubit.state, 22, 40);
      expect(cubit.undoCount, 2);
      expect(cubit.redoCount, 1);

      cubit.undo();
      expectPanel(cubit.state, 21, 40);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 2);

      cubit.undo();
      expectPanel(cubit.state, 20, 40);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 3);

      for (final value in [21, 22, 23]) {
        cubit.redo();
        expect(cubit.state.volume, value);
      }

      expect(cubit.redoCount, 0);
      expect(cubit.undoCount, 3);

      unawaited(cubit.close());
    });

    test('keeps explicit groups for different parameters separate', () {
      final cubit = PanelConfigCubit();

      final volumeGroup = cubit.beginHistoryGroup('volume');
      cubit
        ..updateVolume(21)
        ..updateVolume(22);
      cubit.endHistoryGroup(volumeGroup);

      final brightnessGroup = cubit.beginHistoryGroup('brightness');
      cubit.updateBrightness(50);
      cubit.endHistoryGroup(brightnessGroup);

      expect(cubit.undoCount, 2);

      cubit.undo();
      expectPanel(cubit.state, 22, 40);

      cubit.undo();
      expectPanel(cubit.state, 20, 40);

      unawaited(cubit.close());
    });

    test('keeps two ended groups on the same parameter separate', () {
      final cubit = PanelConfigCubit();

      final firstDrag = cubit.beginHistoryGroup('volume');
      cubit.updateVolume(21);
      cubit.updateVolume(22);
      cubit.endHistoryGroup(firstDrag);

      final secondDrag = cubit.beginHistoryGroup('volume');
      cubit.updateVolume(23);
      cubit.updateVolume(24);
      cubit.endHistoryGroup(secondDrag);

      expect(cubit.undoCount, 2);

      cubit.undo();
      expectPanel(cubit.state, 22, 40);

      cubit.undo();
      expectPanel(cubit.state, 20, 40);

      unawaited(cubit.close());
    });

    test('ignores ending a stale group id', () {
      final cubit = PanelConfigCubit();
      final activeGroup = cubit.beginHistoryGroup('volume');

      cubit
        ..updateVolume(21)
        ..endHistoryGroup('stale-group')
        ..updateVolume(22)
        ..endHistoryGroup(activeGroup);

      expect(cubit.undoCount, 1);
      cubit.undo();
      expectPanel(cubit.state, 20, 40);

      unawaited(cubit.close());
    });

    test('retains one logical slot for a very long gesture', () {
      final cubit = PanelConfigCubit();

      cubit.beginHistoryGroup();
      for (var value = 1; value <= 12000; value += 1) {
        cubit.updateVolume(value);
      }
      cubit.endHistoryGroup();

      expect(cubit.undoCount, 1);
      expect(cubit.state.volume, 12000);

      cubit.undo();
      expect(cubit.state.volume, 20);
      expect(cubit.redoCount, 1);

      cubit.redo();
      expect(cubit.state.volume, 12000);

      unawaited(cubit.close());
    });

    test(
      'a grouped drag consumes one limit slot and preserves prior edits',
      () {
        final cubit = PanelConfigCubit(limit: 3);

        cubit
          ..updateVolume(21)
          ..updateVolume(22);

        final drag = cubit.beginHistoryGroup('volume');
        for (final value in [23, 24, 25, 26, 27, 28, 29, 30]) {
          cubit.updateVolume(value);
        }
        cubit.endHistoryGroup(drag);

        expect(cubit.undoCount, 3);

        cubit.undo();
        expectPanel(cubit.state, 22, 40);

        cubit.undo();
        expectPanel(cubit.state, 21, 40);

        cubit.undo();
        expectPanel(cubit.state, 20, 40);
        expect(cubit.undoCount, 0);

        unawaited(cubit.close());
      },
    );
  });

  group('step counts', () {
    test('counts only executable steps when shouldReplay filters states', () {
      final cubit = CounterCubit(
        shouldReplayCallback: (value) => !value.isEven,
      );

      cubit
        ..increment()
        ..increment()
        ..increment();

      expect(cubit.undoCount, 1);
      expect(cubit.canUndo, isTrue);

      cubit.undo();
      expect(cubit.state, 1);
      expect(cubit.undoCount, 0);
      expect(cubit.canUndo, isFalse);
      expect(cubit.redoCount, 1);
      expect(cubit.canRedo, isTrue);

      cubit.redo();
      expect(cubit.state, 3);
      expect(cubit.redoCount, 0);
      expect(cubit.canRedo, isFalse);

      unawaited(cubit.close());
    });
  });

  group('skeleton synchronization', () {
    test('does not record skeleton states or stop undo on them', () async {
      final cubit = PanelConfigCubit(limit: 1);
      final states = <PanelState>[];
      final subscription = cubit.stream.listen(states.add);

      cubit.showSkeleton();
      expect(cubit.state.skeleton, isTrue);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 0);
      expect(cubit.canUndo, isFalse);
      expect(cubit.canRedo, isFalse);

      cubit.loadReady(80, 60);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 0);
      expect(cubit.canUndo, isTrue);
      expect(cubit.canRedo, isFalse);

      cubit.undo();
      expectPanel(cubit.state, 20, 40);
      expect(cubit.state.skeleton, isFalse);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 1);
      expect(cubit.canRedo, isTrue);

      cubit.redo();
      expectPanel(cubit.state, 80, 60);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 0);

      await cubit.close();
      await subscription.cancel();
      expect(
        states.any(
          (state) =>
              state.volume == 20 && state.brightness == 40 && !state.skeleton,
        ),
        isTrue,
      );
    });

    test('does not count skeleton frames as undo slots', () {
      final cubit = PanelConfigCubit(limit: 3);

      cubit
        ..updateVolume(21)
        ..updateVolume(22)
        ..updateVolume(23);

      cubit.showSkeleton(volume: 23, brightness: 40);
      cubit.showSkeleton(volume: 24, brightness: 41);
      cubit.loadReady(80, 60);

      // The ready state is one logical step; the two skeleton frames add
      // none. The existing count limit still trims the oldest real step.
      expect(cubit.undoCount, 3);

      cubit.undo();
      expectPanel(cubit.state, 23, 40);

      cubit.undo();
      expectPanel(cubit.state, 22, 40);

      cubit.undo();
      expectPanel(cubit.state, 21, 40);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 3);

      unawaited(cubit.close());
    });

    test('keeps redo count consistent after skeleton-era undo', () {
      final cubit = PanelConfigCubit();

      cubit.updateVolume(21);
      cubit.showSkeleton();
      cubit.loadReady(30, 40);

      expect(cubit.undoCount, 2);
      cubit.undo();
      expectPanel(cubit.state, 21, 40);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 1);

      cubit.redo();
      expectPanel(cubit.state, 30, 40);
      expect(cubit.undoCount, 2);
      expect(cubit.redoCount, 0);

      cubit.undo();
      expectPanel(cubit.state, 21, 40);
      expect(cubit.undoCount, 1);
      expect(cubit.redoCount, 1);

      cubit.redo();
      expectPanel(cubit.state, 30, 40);

      cubit.undo();
      cubit.undo();
      expectPanel(cubit.state, 20, 40);
      expect(cubit.undoCount, 0);
      expect(cubit.redoCount, 2);

      unawaited(cubit.close());
    });
  });

  group('ReplayBloc gesture groups', () {
    test('coalesces Bloc state frames into one undo step', () {
      final bloc = GestureBloc();

      bloc.beginGesture();
      const frameValues = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
      for (final value in frameValues) {
        bloc.frame(value);
      }
      bloc.endGesture();

      expect(bloc.undoCount, 1);
      expect(bloc.redoCount, 0);

      bloc.undo();
      expect(bloc.state, 0);
      expect(bloc.undoCount, 0);
      expect(bloc.redoCount, 1);

      bloc.redo();
      expect(bloc.state, 12);
      expect(bloc.undoCount, 1);
      expect(bloc.redoCount, 0);

      unawaited(bloc.close());
    });
  });
}
