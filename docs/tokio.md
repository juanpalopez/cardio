# Coming from Tokio

Blood has no `async`/`await`, so what the Rust compiler does with an `async fn` you write yourself: an enum case for the state and a step function that moves it on. Or let the optional [translator](await.md) write it. A step is Tokio's `poll`, with the state passed in and out instead of pinned.

| Tokio | Cardio |
|---|---|
| `block_on(f)` on a `current_thread` runtime | `cardio.run(first, step, cancel)` |
| `async fn`, `.await` | step functions, or `async fn` and `await f(..)` with the [translator](await.md) |
| `Future::poll` | your `step`, or `x_step` of a wait |
| `Poll::Pending`, `Poll::Ready(v)` | `.Wait(state)`, `.Done(v)` |
| `tokio::spawn(f)` | `cx.spawn(task)`, `cx.spawn_detached(task)` |
| `handle.await` | `cardio.join(move h)`, then `join_step` |
| dropping a `JoinHandle` | `h.detach(mut cx)` |
| `handle.abort()` | `h.cancel(mut cx)`, or `cx.cancel(id)` |
| `Waker::wake` | `cx.wake(id)` |
| `yield_now().await` | `cx.wake(cx.me())`, then answer `.Wait` |
| `time::sleep`, `sleep_until` | `cardio.sleep`, `cardio.sleep_until` |
| `time::interval` | `cardio.sleep_until`, adding the period to the last `due` |
| `time::timeout(d, f)` | `cardio.timeout(d, w)` |
| `select!` with `biased` | `cardio.any`, `cardio.any_of` |
| `try_join!` | `cardio.all`, `cardio.all_of` |
| `TcpListener::bind`, `accept` | `cardio.listen`, `cardio.accept` |
| `TcpStream::connect` | `cardio.connect` |
| `read_buf`, `write_all` | `cardio.read`, `cardio.write` |
| dropping a `TcpStream` | `c.close(mut cx)` |
| `time::pause()` in tests | [the simulated environment](testing.md) |

## What behaves differently

- **Cancelling is a function you write.** Rust drops a future; Cardio calls your `cancel` with the task's state, and it can use `cx`.
- **Cancelling a join cancels the joined task.** In Tokio, dropping a `JoinHandle` lets the task run on. Detach it for that.
- **You can't drop a handle by accident.** The compiler makes you join, detach or cancel it.
- **`run` ends cleanly.** When the first task ends, all others are cancelled, and their `cancel` functions have run before `run` returns.
- **A deadlock is an error.** When nothing can wake any task, `run` fails with `Stuck` instead of hanging.
- **Reads and writes take the buffer and give it back.** They don't borrow it, and a read that is given up drops it. See [Network](network.md).
- **All tasks of a program share one enum and one result type.**

## Not there yet

Channels, several worker threads, UDP, splitting a connection into two halves, and anything like `spawn_blocking`. Only code on the same thread can wake a task.
