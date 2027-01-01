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

`send` and `recv` are [waits like any other](waiting.md), so they work in `timeout`, `any` and `any_of`.

## Workers

In this program (`examples/guide/channels.ablood`), four workers take page numbers from one channel and send sizes to another:

```blood
/// Sends the pages 1 to `last` to the workers.
async fn list(pages: cardio.Sender<u64>, last: u64) {
    defer pages.close(mut cx)
    for page in 1..last + 1 { let _ = await cardio.send(pages, page) }
}

/// Takes pages until there are no more, and sends the size of each. The sleep stands in for the work.
async fn worker(pages: cardio.Receiver<u64>, sizes: cardio.Sender<u64>) needs { std.sys.Clock } {
    defer pages.close(mut cx)
    defer sizes.close(mut cx)
    while await cardio.recv(pages) is .Some(page) {
        await cardio.sleep(std.time.millis(20))
        let _ = await cardio.send(sizes, page * 10)
    }
}

/// Adds up the sizes until all workers have closed their sender.
pub async fn crawl(last: u64) -> u64 {
    let (page_tx: cardio.Sender<u64>, page_rx: cardio.Receiver<u64>) = cardio.channel<u64>(8)
    let (size_tx: cardio.Sender<u64>, size_rx: cardio.Receiver<u64>) = cardio.channel<u64>(8)
    defer size_rx.close(mut cx)
    for _ in 0..4 { cx.spawn(worker(page_rx.share(), size_tx.share())) }
    // The workers have handles of their own now.
    page_rx.close(mut cx)
    size_tx.close(mut cx)
    cx.spawn(list(move page_tx, last))
    let sum: u64 = 0
    while await cardio.recv(size_rx) is .Some(size) { sum += size }
    sum
}
```

Each function closes its handles with `defer`, also when its task is cancelled. Blood refuses a program that forgets one. Handles that are used after a wait need their type written, as in `page_tx: cardio.Sender<u64>`.

## How a channel ends

- **When all senders are closed**, receivers get the items that are left, and then `.None`. While the last item is promised to a receiver that hasn't taken it yet, the others go on waiting, because it comes back if that `recv` is cancelled. Close the handles you don't need any more, as `crawl` does above: a task that keeps a sender keeps the channel open.
- **When all receivers are closed**, items that are left are dropped, and every `send` gives its item back.
- **Close a handle only after its waits have ended or were cancelled.** A `send` that outlives the last sender gives its item back.
- **If all tasks wait for each other**, `run` fails with [`Stuck`](tasks.md#stuck) instead of hanging.

## What to expect

- **Items keep their order**, and waiting tasks are served in the order they came. `try_send` and `try_recv` can't jump that line.
- **Cancelling a `recv` loses nothing.** The item stays in the channel or goes to the next receiver. Cancelling a `send` drops the item, which was then not sent.
- **A task can do 128 sends and receives in a row**, counted together with [reads and writes](network.md). Then the others have their turn.
- **For a single answer**, use a channel with room for one: send its `Sender` along with the question.
- **The plain handles belong to the tasks of one `run` or `run_on` at a time**, on any of its [workers](workers.md). Another `run` can use them once the first has ended. If one on another thread uses them while the first still goes on, the program traps with `channel_is_free_for_this_run`, because a loop can't wake another's tasks. If its tasks only wait for each other, the first `run` may fail with `Stuck` before that. Give the other thread a [handle of its own](#other-threads) instead.

## Linear items

A channel can carry `linear` values, such as a `Conn`. They can't just be dropped, so close such a channel with `rx.close_with(mut cx, drop)`, and with step functions cancel a `send` with `cardio.send_cancel_with(move w, mut cx, drop)`. Both take a function for items that are left, such as `{ move c, mut cx => c.close(mut cx) }`. To send a connection to another worker, [detach it](workers.md#connections) first.

## Events from another thread

Some libraries only have calls that block, such as "wait for the next event". Let a thread make those calls and hand what it gets to your tasks through `cardio.channel_from_thread`. It makes a channel before `run` starts, with an `Inlet` for other threads and a `Receiver` for a task. In this program (`examples/feed/main.ablood`), this runs on the thread:

```blood
/// Runs on a thread of its own.
fn read_events(tx: cardio.Inlet<str>) needs { std.sys.Clock } {
    let n: u64 = 1
    while next_event(n) is .Some(event) {
        // Nobody listens any more.
        if tx.send(event) is .Err(_) { break }
        n += 1
    }
    tx.finish()
}
```

And these are the tasks, and the function that starts both sides:

```blood
/// Starts a task for each event, until no more will come.
async fn listen(events: cardio.Receiver<str>) -> u64 fails { cardio.Cancelled } {
    defer events.close(mut cx)
    let started: Vec<cardio.Task<Handle>> = []
    while await cardio.recv(events) is .Some(event) { started.push(cx.spawn(handle(event))) }
    let sum: u64 = 0
    for t in started { sum += await t? }
    sum
}
```

```blood
fn serve() -> u64 needs { std.sys.Poll, std.sys.Clock, std.tasks.Tasks } fails { cardio.Cancelled, cardio.Stuck, std.sys.IoError } {
    let (tx, rx) = cardio.channel_from_thread<str>(64)
    defer tx.close()
    scope {
        let thread = fork { read_events(tx) }
        defer thread.join_ok()
        cardio.run(listen(move rx))?
    }
}
```

- **Any number of threads can borrow the inlet `tx`.** `tx.send(move item)` blocks the thread while the channel is full, and gives `.Err(item)` when nobody will receive it.
- **Call `tx.finish()` when no more will come.** Then the tasks get what is left and the end. Without it, `run` waits for more. `tx.close()` does that too, but a `fork` can't call it, because it only borrows `tx`.
- **The thread can begin before `run` does.** What it sends waits in the channel, and when that is full, the thread waits.
- **`defer thread.join_ok()`** makes `serve` wait for the thread also when `run` fails. From then on `tx.send` gives `.Err`, so the thread can stop.

`channel_from_thread` comes with the version after 0.2.0.

## Other threads

Inside a task, `tx.to_thread(mut cx)?` and `rx.to_thread(mut cx)?` make a handle for a thread that runs no tasks. The original stays yours, so close it if you don't need it. On the other thread:

| Write | What happens |
|---|---|
| `tx.send(move item)` | Blocks the thread while the channel is full. The result is as for `cardio.send` |
| `rx.recv()` | Blocks the thread until an item comes. `.None` when no more will |
| `tx.close()`, `rx.close()` | Gives the handle up |

Give such a handle to [blocking work](blocking.md) as its input, for example to read a large file piece by piece, or to a `std.sys.Thread` of your own. As long as one is open, `run` waits instead of failing with `Stuck`, because the thread may still send something.

These handles never block the thread that runs the tasks: a `send` or `recv` in a task that would have to wait traps with `this_thread_may_block`. That can also happen to blocking work, [when the system has no thread left](blocking.md#what-to-expect).

## With step functions

The same program (`examples/steps/crawl.blood`) has these tasks:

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

Next: [Blocking work](blocking.md)
