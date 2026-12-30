---
title: Blocking work
description: "Run slow work, such as reading a file, on another thread while other tasks go on."
order: 60
---

# Blocking work

A worker runs its tasks on one thread, so a call that blocks holds up all of them. That includes reading files, `std.sys.Dns`, waiting for another program and long calculations. (For programs that mostly calculate, [several workers](workers.md) are cheaper.) `cardio.blocking` does such work on a thread of its own and lets a task wait for the result.

The translator can't pass a function to an `await`, so put the work into a small [wait of your own](waiting.md#an-operation-of-your-own) once, and await that. This counts the lines of a file (`examples/guide/blocking.ablood`):

```blood
/// The blocking part. It runs on a thread of its own.
fn count_lines(move path: str) -> Option<u64> needs { std.sys.Fs } {
    let text: Option<str> = try std.sys.Fs.read_text(path)
    match move text { .Some(t) => .Some(t.split("\n").len() - 1), .None => .None }
}

/// A wait for it.
pub linear struct Lines { priv w: cardio.Blocking<str, Option<u64>> }
pub fn lines(path: str) -> Lines { Lines { w: cardio.blocking(path.clone()) } }
pub fn lines_step<S: ?Discard, R>(move l: Lines, mut cx: cardio.Cx<S, R>) -> cardio.Step<Lines, Option<u64>> needs { std.sys.Threads, std.sys.Fs } {
    let Lines { w } = move l
    match move cardio.blocking_step(move w, mut cx, { move job => job.run(count_lines) }) {
        .Wait(w) => .Wait(Lines { w: move w })
        .Done(n) => .Done(n)
    }
}
pub fn lines_cancel<S: ?Discard, R>(move l: Lines, mut cx: cardio.Cx<S, R>) {
    let Lines { w } = move l
    cardio.blocking_cancel(move w, mut cx)
}
```

Copy the last three functions for work of your own and change the names, the input `str`, the result `Option<u64>` and `count_lines`. From then on it is a wait like any other:

```blood
/// The lines of two files, read at the same time.
pub async fn both(a: str, b: str) -> u64 needs { std.sys.Threads, std.sys.Fs } {
    let (x, y) = await cardio.all(lines(a), lines(b))
    (x ?? 0) + (y ?? 0)
}
```

The threads need the capability `Scheduler`, which is part of the [install command](start.md#add-cardio).

## What to expect

- **`work` can't use locals of the function around it**, because the thread may outlive them. Put everything into the input. Several values fit in a struct or tuple.
- **Work that has begun can't be stopped.** After a `timeout` or a cancel, your task goes on at once, the thread finishes, and the result is dropped. `run` returns only when all threads have ended.
- **Up to 512 threads work at once**, as in Tokio. More work waits in line. With [several workers](workers.md), each gets an equal share of the 512.
- **Every piece of work starts a new thread.** In our measurements that took about 0.09 ms from start to result. For many small pieces, start one thread and send it the work through a [channel](channels.md#other-threads).
- **A trap in the work ends the program**, as it does anywhere in Blood.
- **If the system has no thread left**, the worker does the work itself and the other tasks wait meanwhile. Work that then has to wait for a [channel](channels.md#other-threads) can't go on, because the task at the other end can't run. It traps with `this_thread_may_block` instead of hanging.

## With step functions

`examples/steps/lines.blood` has the same `count_lines`, and a task that waits for it:

```blood
pub linear enum Job { Count { w: cardio.Blocking<str, Option<u64>> } }

fn step(move job: Job, mut cx: cardio.Cx<Job, Option<u64>>) -> cardio.Step<Job, Option<u64>> needs { std.sys.Threads, std.sys.Fs } {
    match move job {
        .Count(w) => match move cardio.blocking_step(move w, mut cx, { move job => job.run(count_lines) }) {
            .Wait(w) => .Wait(.Count(move w))
            .Done(n) => .Done(n)
        }
    }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, Option<u64>>) {
    match move job { .Count(w) => cardio.blocking_cancel(move w, mut cx) }
}
```

- **`cardio.blocking(move input)`** makes the wait.
- **`cardio.blocking_step(move w, mut cx, { move job => job.run(work) })`** starts the work at its first step. `work` is a function that takes the input and returns the result.
- **`cardio.blocking_cancel(move w, mut cx)`** gives it up. For a `linear` input, use `blocking_cancel_with(move w, mut cx, drop)`; `drop` gets the input if the work hasn't begun.

Next: [Several CPUs](workers.md)
