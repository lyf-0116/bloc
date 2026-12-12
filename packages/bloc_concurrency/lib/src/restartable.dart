import 'dart:async';

import 'package:bloc/bloc.dart';

/// Process only one event by cancelling any pending events and
/// processing the new event immediately.
///
/// Avoid using [restartable] if you expect an event to have
/// immediate results -- it should only be used with asynchronous APIs.
///
/// **Note**: any currently running handler will be cancelled if a new event is
/// added before it completes. When a pending event handler is canceled, all
/// subsequent `emit` calls are ignored and any `emit.onEach`/`emit.forEach`
/// subscriptions are canceled but any pending [Future] or I/O operations will
/// continue running to completion. It is recommended to always check
/// `emit.isDone` across any async gap to avoid scheduling/performing expensive
/// computations.
///
/// Each event is mapped as soon as it is received. Cancellation of a previous
/// invocation never pauses or queues the event stream, so a slow cancellation
/// cannot delay newer events. Only the most recently mapped stream can emit.
///
/// This transformer applies only to its registered handler. Different handlers
/// registered on the same [Bloc] operate on independent stream pipelines and do
/// not affect each other.
EventTransformer<Event> restartable<Event>() {
  return (events, mapper) {
    return events.transform(_RestartableStreamTransformer(mapper));
  };
}

class _RestartableStreamTransformer<T> extends StreamTransformerBase<T, T> {
  _RestartableStreamTransformer(this.mapper);

  final EventMapper<T> mapper;

  @override
  Stream<T> bind(Stream<T> stream) {
    final controller = stream.isBroadcast
        ? StreamController<T>.broadcast(sync: true)
        : StreamController<T>(sync: true);

    StreamSubscription<T>? sourceSubscription;
    _MappedStream<T>? mapped;
    var isSourceDone = false;
    var isClosed = false;

    void closeIfReady() {
      if (isClosed || !isSourceDone || mapped != null) return;
      isClosed = true;
      controller.close().ignore();
    }

    void onData(T event) {
      final previous = mapped;
      mapped = null;
      if (previous != null) {
        // The previous subscription is cancelled asynchronously so a slow
        // cancellation can never pause the source and queue newer events.
        try {
          previous.subscription?.cancel().ignore();
          // ignore: avoid_catches_without_on_clauses
        } catch (_) {
          // A stale cancellation must not prevent the latest event from
          // running.
        }
      }

      final current = _MappedStream<T>();
      mapped = current;

      final Stream<T> mappedStream;
      try {
        mappedStream = mapper(event);
        // ignore: avoid_catches_without_on_clauses
      } catch (error, stackTrace) {
        mapped = null;
        controller.addError(error, stackTrace);
        closeIfReady();
        return;
      }

      try {
        // ignore: cancel_subscriptions
        final subscription = mappedStream.listen(
          (data) {
            if (identical(mapped, current)) controller.add(data);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (identical(mapped, current)) {
              controller.addError(error, stackTrace);
            }
          },
          onDone: () {
            current.isDone = true;
            if (identical(mapped, current)) {
              mapped = null;
              closeIfReady();
            }
          },
        );

        if (current.isDone) {
          if (identical(mapped, current)) {
            mapped = null;
            closeIfReady();
          }
        } else {
          current.subscription = subscription;
        }
        // ignore: avoid_catches_without_on_clauses
      } catch (error, stackTrace) {
        if (identical(mapped, current)) {
          mapped = null;
          controller.addError(error, stackTrace);
          closeIfReady();
        }
      }
    }

    controller.onListen = () {
      sourceSubscription = stream.listen(
        onData,
        onError: controller.addError,
        onDone: () {
          isSourceDone = true;
          closeIfReady();
        },
      );
    };

    controller.onCancel = () {
      final current = mapped;
      mapped = null;

      final cancellations = <Future<void>>[
        if (sourceSubscription != null) sourceSubscription!.cancel(),
        if (current != null && current.subscription != null)
          current.subscription!.cancel(),
      ];

      if (cancellations.isEmpty) return null;
      return Future.wait<void>(cancellations).then((_) {});
    };

    return controller.stream;
  }
}

class _MappedStream<T> {
  StreamSubscription<T>? subscription;
  bool isDone = false;
}
