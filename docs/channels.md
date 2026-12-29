---
title: Channels
description: "Queues that pass values between tasks, and to and from other threads."
order: 50
---

# Channels

A channel is a queue between tasks. Senders put items in, receivers take them out, and each item goes to one receiver. It holds a fixed number of items: when it is full, senders wait, so a fast task can't flood a slow one.

| Write | What you get |
|---|---|
| `cardio.channel<T>(room)` | A `Sender` and a `Receiver` for a channel that holds up to `room` items |
| `cardio.send(tx, move item)` | A wait until the item is in the channel. Its result is `.Ok(())`, or `.Err(item)` when nobody will receive it |
| `cardio.recv(rx)` | A wait for the next item. Its result is `.Some(item)`, or `.None` when no more will come |
| `tx.try_send(move item, mut cx)` | Sends only if there is room right now. Otherwise `.Err(.Full { item })` or `.Err(.Closed { item })` |
| `rx.try_recv(mut cx)` | Takes only what is there right now. Otherwise `.Err(.Empty)` or `.Err(.Closed)` |
| `tx.share()`, `rx.share()` | One more handle, for another task |
| `tx.close(mut cx)`, `rx.close(mut cx)` | Gives this handle up |

`send` and `recv` are [waits like any other](waiting.md), with a `_step` and a `_cancel` function, so they work in `timeout`, `any` and `any_of`.

## Workers

In this program (`examples/docs/crawl.blood`), four workers take page numbers from one channel and send sizes to another. These are its tasks:

```blood
pub linear enum Job {
    Start
    /// Sends the pages 1 to `last` to the workers.
    List { tx: cardio.Sender<u64>, page: u64, last: u64, w: cardio.Send<u64> }
    /// Takes a page, works on it, and sends its size.
    Next { io: Ends, w: cardio.Recv<u64> }
    Fetch { io: Ends, page: u64, nap: cardio.Sleep }
    Tell { io: Ends, w: cardio.Send<u64> }
    /// Adds up the sizes until all workers have closed their sender.
    Sum { rx: cardio.Receiver<u64>, w: cardio.Recv<u64>, sum: u64 }
}
/// What a worker keeps all the time.
pub linear struct Ends { pages: cardio.Receiver<u64>, sizes: cardio.Sender<u64> }
```

A wait doesn't take the handle, it only names the channel, so a state holds both. `Start` makes the channels and the tasks:

```blood
            .Start => {
                let (page_tx, page_rx) = cardio.channel<u64>(8)
                let (size_tx, size_rx) = cardio.channel<u64>(8)
                for _ in 0..4 {
                    let w = cardio.recv(page_rx)
                    let _ = cx.spawn_detached(.Next { io: Ends { pages: page_rx.share(), sizes: size_tx.share() }, w: move w })
                }
                // The workers have handles of their own now.
                page_rx.close(mut cx)
                size_tx.close(mut cx)
                let first = cardio.send(page_tx, 1)
                let _ = cx.spawn_detached(.List { tx: move page_tx, page: 1, last: 100, w: move first })
                let w = cardio.recv(size_rx)
                now = .Sum { rx: move size_rx, w: move w, sum: 0 }
            }
```

A worker goes on until there are no more pages:

```blood
            .Next { io, w } => match move cardio.recv_step(move w, mut cx) {
                .Wait(w) => { return .Wait(.Next { io: move io, w: move w }) }
                .Done(.Some(page)) => { now = .Fetch { io: move io, page, nap: cardio.sleep(std.time.millis(20)) } }
                .Done(.None) => { hang_up(move io, mut cx); return .Done(0) }
            }
```

```blood
fn hang_up(move io: Ends, mut cx: cardio.Cx<Job, u64>) {
    let Ends { pages, sizes } = move io
    pages.close(mut cx)
    sizes.close(mut cx)
}
```

## How a channel ends

- **When all senders are closed**, receivers get the items that are left, and then `.None`. While the last item is promised to a receiver that hasn't taken it yet, the others go on waiting, because it comes back if that `recv` is cancelled. Close the handles you don't need any more, as `Start` does above: a task that keeps a sender keeps the channel open.
- **When all receivers are closed**, items that are left are dropped, and every `send` gives its item back.
- **Close a handle only after its waits have ended or were cancelled.** A `send` that outlives the last sender gives its item back.
- **If all tasks wait for each other**, `run` fails with [`Stuck`](tasks.md#stuck) instead of hanging.

## What to expect

- **Items keep their order**, and waiting tasks are served in the order they came. `try_send` and `try_recv` can't jump that line.
- **Cancelling a `recv` loses nothing.** The item stays in the channel or goes to the next receiver. Cancelling a `send` drops the item, which was then not sent.
- **A step can do 128 sends and receives**, counted together with [reads and writes](network.md). Then the others have their turn.
- **For a single answer**, use a channel with room for one: send its `Sender` along with the question.

- **The plain handles belong to the tasks of one `run` or `run_on` at a time**, on any of its [workers](workers.md). Another `run` can use them once the first has ended. If one on another thread uses them while the first still goes on, the program traps with `channel_is_free_for_this_run`, because a loop can't wake another's tasks. If its tasks only wait for each other, the first `run` may fail with `Stuck` before that. Give the other thread a [handle of its own](#other-threads) instead.

## Linear items

A channel can carry `linear` values, such as a `Conn`. They can't just be dropped, so use the forms that take a function for items that are left: `cardio.send_cancel_with(move w, mut cx, drop)` and `rx.close_with(mut cx, drop)`, with `drop` such as `{ move c, mut cx => c.close(mut cx) }`. To send a connection to another worker, [detach it](workers.md#connections) first.

## Other threads

`tx.to_thread(mut cx)?` and `rx.to_thread(mut cx)?` make a handle for a thread that runs no tasks. The original stays yours, so close it if you don't need it. On the other thread:

| Write | What happens |
|---|---|
| `tx.send(move item)` | Blocks the thread while the channel is full. The result is as for `cardio.send` |
| `rx.recv()` | Blocks the thread until an item comes. `.None` when no more will |
| `tx.close()`, `rx.close()` | Gives the handle up |

Give such a handle to [blocking work](blocking.md) as its input, for example to read a large file piece by piece, or to a `std.sys.Thread` of your own. As long as one is open, `run` waits instead of failing with `Stuck`, because the thread may still send something.

These handles never block the thread that runs the tasks: a `send` or `recv` in a step that would have to wait traps with `this_thread_may_block`. That can also happen to blocking work, [when the system has no thread left](blocking.md#what-to-expect).

Next: [Blocking work](blocking.md)
