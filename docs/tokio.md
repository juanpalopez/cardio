---
title: Coming from Tokio
description: "What each Tokio call becomes in Cardio, and what behaves differently."
order: 80
---

# Coming from Tokio

Blood has no `async`/`await`. What the Rust compiler does with an `async fn`, Cardio's [translator](translation.md) does here: it makes an enum case for the state and a step function that moves it on. You can also write those [yourself](steps.md). A step is Tokio's `poll`, with the state passed in and out instead of pinned.

| Tokio | Cardio |
|---|---|
| `async fn`, `.await` | `async fn` and `await f(..)` |
| `#[tokio::main] async fn main` | `async fn main` |
| `block_on(f)` on a `current_thread` runtime | `cardio.run(f(..))` |
| `block_on(f)` on a `multi_thread` runtime | `cardio.run_on(workers, f(..))` |
| your own threads around a runtime | `cardio.team(workers, first)`; see [Cardio in a library](libraries.md) |
| `tokio::spawn(f)` | `cx.spawn(f(..))` |
| starting a task on another thread | `cx.spawn_on(worker, f(..))`; see below |
| `handle.await` | `await h` |
| dropping a `JoinHandle` | dropping the `cardio.Task` |
| `handle.abort()` | `h.cancel(mut cx)`, or `cx.cancel(id)` |
| `Waker::wake` | `cx.wake(id)` |
| `time::sleep`, `sleep_until` | `cardio.sleep`, `cardio.sleep_until` |
| `time::interval` | `cardio.sleep_until`, adding the period to the last `due` |
| `time::timeout(d, f)` | `cardio.timeout(d, w)` |
| `select!` with `biased` | `cardio.any`, `cardio.any_of` |
| `try_join!` | `cardio.all`, `cardio.all_of` |
| `TcpListener::bind`, `accept` | `cardio.listen`, `cardio.accept` |
| `TcpListener::from_std`, `TcpStream::from_std` | `cardio.listen_on`, `cardio.loose_conn` |
| `TcpStream::connect` | `cardio.connect` |
| `read_buf`, `write_all` | `cardio.read`, `cardio.write` |
| dropping a `TcpStream` | `c.close(mut cx)` |
| `reqwest::get(url)`, `resp.chunk()` | `cardio.https.send` or `open`, `cardio.https.next`; see [HTTPS](https.md) |
| `mpsc::channel(n)` | `cardio.channel<T>(n)`; the receiver can be shared too |
| `tx.send(v).await`, `rx.recv().await` | `cardio.send(tx, move v)`, `cardio.recv(rx)` |
| `tx.try_send(v)`, `rx.try_recv()` | `tx.try_send(move v, mut cx)`, `rx.try_recv(mut cx)` |
| `tx.clone()`, dropping `tx` | `tx.share()`, `tx.close(mut cx)` |
| `oneshot::channel()` | `cardio.channel<T>(1)` |
| `tx.blocking_send(v)`, `rx.blocking_recv()` | `send` and `recv` of the handles from `tx.to_thread(mut cx)?` and `rx.to_thread(mut cx)?`. A channel made outside `run`: [`cardio.channel_from_thread`](channels.md#events-from-another-thread) |
| `spawn_blocking(f)` | `cardio.blocking`, inside a [small wait of your own](blocking.md) |
| `time::pause()` in tests | [the simulated environment](testing.md) |

With [step functions](steps.md) these differ:

| Tokio | Cardio |
|---|---|
| `Future::poll` | your `step`, or `x_step` of a wait |
| `Poll::Pending`, `Poll::Ready(v)` | `.Wait(state)`, `.Done(v)` |
| `block_on(f)` | `cardio.run(first, step, cancel)`, `cardio.run_on(workers, first, step, cancel)` |
| `tokio::spawn(f)` | `cx.spawn(task)`, `cx.spawn_detached(task)` |
| `handle.await` | `cardio.join(move h)`, then `join_step` |
| dropping a `JoinHandle` | `h.detach(mut cx)` |
| `yield_now().await` | `cx.wake(cx.me())`, then answer `.Wait` |

## What behaves differently

- **Cancelling runs your `defer`s.** Rust drops a future and all it holds. In Cardio, what must be given back needs a `defer`, such as `defer c.close(mut cx)`, and the compiler reminds you.
- **Cancelling a task cancels those it started and never awaited.** In Tokio, dropping a `JoinHandle` always lets the task run on. With step functions you decide: a handle has to be joined, detached or cancelled.
- **`run` ends cleanly.** When the first task ends, all others are cancelled, and their `defer`s have run before `run` returns.
- **A deadlock is an error.** When nothing can wake any task, `run` fails with `Stuck` instead of hanging.
- **Reads and writes take the buffer and give it back.** They don't borrow it, and a read that is given up drops it. See [Network](network.md).
- **Channel handles are closed, not dropped.** The compiler reminds you.
- **Blocking work starts a new thread each time.** Tokio keeps idle threads for the next piece.
- **Tasks stay on their worker.** Tokio moves waiting work to idle threads. In Cardio, `cx.spawn` stays on the same CPU, and you spread work with `cx.spawn_on`. See [Several CPUs](workers.md).

## Not there yet

`broadcast` and `watch` channels, channels without a limit, UDP, and splitting a connection into two halves. Other threads can wake a task only through a channel.

Next: [What's new](changes.md)
