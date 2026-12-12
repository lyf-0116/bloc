import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('restartable', () {
    test('processes only the latest event and cancels remaining', () async {
      final states = <int>[];
      final bloc = CounterBloc(restartable())..stream.listen(states.add);
      Future<void> addEvents() async {
        const spacer = Duration(milliseconds: 10);
        await Future<void>.delayed(spacer);
        bloc.add(Increment());
        await Future<void>.delayed(spacer);
        bloc.add(Increment());
        await Future<void>.delayed(spacer);
        bloc.add(Increment());
        await Future<void>.delayed(spacer);
      }

      await tick();
      await addEvents();

      expect(
        bloc.onCalls,
        equals([Increment(), Increment(), Increment()]),
      );

      await wait();

      expect(bloc.onEmitCalls, equals([Increment()]));
      expect(states, equals([1]));

      await tick();
      await addEvents();

      expect(
        bloc.onCalls,
        equals([
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
        ]),
      );

      await wait();

      expect(
        bloc.onEmitCalls,
        equals([Increment(), Increment()]),
      );

      expect(states, equals([1, 2]));

      await tick();
      await addEvents();

      expect(
        bloc.onCalls,
        equals([
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
        ]),
      );

      await wait();

      expect(
        bloc.onEmitCalls,
        equals([Increment(), Increment(), Increment()]),
      );

      expect(states, equals([1, 2, 3]));

      await bloc.close();

      expect(
        bloc.onCalls,
        equals([
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
          Increment(),
        ]),
      );

      expect(
        bloc.onEmitCalls,
        equals([Increment(), Increment(), Increment()]),
      );

      expect(states, equals([1, 2, 3]));
    });

    test(
      'starts newer events without waiting for stale cancellation',
      () async {
        final source = StreamController<int>();
        final release = Completer<void>();
        final started = <int>[];
        final mapped = <int, StreamController<int>>{};
        final received = <int>[];
        final done = Completer<void>();

        restartable<int>()(source.stream, (event) {
          started.add(event);
          final controller = StreamController<int>(
            onCancel: () => release.future,
          );
          mapped[event] = controller;
          return controller.stream;
        }).listen(received.add, onDone: done.complete);

        source
          ..add(1)
          ..add(2)
          ..add(3);
        await tick();

        expect(started, [1, 2, 3]);

        mapped[3]!.add(3);
        await tick();

        expect(received, [3]);

        release.complete();
        await mapped[3]!.close();
        await source.close();
        await done.future.timeout(const Duration(seconds: 1));
      },
    );

    test('does not queue a burst while cancellations are pending', () async {
      final source = StreamController<int>();
      final release = Completer<void>();
      final started = <int>[];

      final subscription = restartable<int>()(source.stream, (event) {
        started.add(event);
        return StreamController<int>(onCancel: () => release.future).stream;
      }).listen(null);

      for (var event = 0; event < 100; event++) {
        source.add(event);
      }
      await tick();

      expect(started, List<int>.generate(100, (index) => index));

      release.complete();
      await tick();
      await subscription.cancel();
      await source.close();
    });

    test('continues after mapper and mapped stream errors', () async {
      final source = StreamController<int>();
      final errors = <Object>[];
      final received = <int>[];
      final done = Completer<void>();

      restartable<int>()(source.stream, (event) {
        if (event == 0) throw StateError('mapper failed');
        if (event == 1) {
          return Stream<int>.error(ArgumentError('stream failed'));
        }
        return Stream<int>.value(event);
      }).listen(
        received.add,
        onError: errors.add,
        onDone: done.complete,
      );

      source
        ..add(0)
        ..add(1)
        ..add(2);
      await source.close();
      await done.future.timeout(const Duration(seconds: 1));

      expect(errors, [
        isA<StateError>(),
        isA<ArgumentError>(),
      ]);
      expect(received, [2]);
    });

    test('counts every scan and ignores stale results', () async {
      final results = {
        for (var event = 0; event < 100; event++) event: Completer<int>(),
      };
      final bloc = _ScanBloc(results);
      final states = <int>[];
      final subscription = bloc.stream.listen(states.add);

      for (var event = 0; event < 100; event++) {
        bloc.add(event);
      }
      await tick();

      expect(bloc.started, List<int>.generate(100, (index) => index));
      expect(bloc.state, 100);

      for (var event = 99; event >= 0; event--) {
        results[event]!.complete(1);
        await tick();
      }

      expect(bloc.state, 101);
      expect(states.last, 101);

      await bloc.close();
      await subscription.cancel();
    });
  });
}

class _ScanBloc extends Bloc<int, int> {
  _ScanBloc(this.results) : super(0) {
    on<int>(
      (event, emit) async {
        started.add(event);
        emit(state + 1);
        final result = await results[event]!.future;
        emit(state + result);
      },
      transformer: restartable(),
    );
  }

  final Map<int, Completer<int>> results;
  final started = <int>[];
}
