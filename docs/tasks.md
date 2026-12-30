---
title: Tasks
description: "Start, await, cancel and wake tasks, and the rules they live by."
order: 20
---

# Tasks

## Start and await

`cx.spawn(f(..))` starts an `async fn` as a task. The new task first runs when the current one waits. Keep the result to await it later, or drop it and the task runs on alone. This function (`examples/guide/tasks.ablood`) starts many workers and adds up their results:

```blood
async fn worker(id: u64) -> u64 needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(20))
    id
}

pub async fn crew(n: u64) -> u64 fails { cardio.Cancelled } {
    let started: Vec<cardio.Task<Worker>> = []
    for id in 0..n { started.push(cx.spawn(worker(id))) }
    let sum: u64 = 0
    for w in started { sum += await w? }
    sum
}
```

With `n` at 1000 it takes 20 ms, because all workers sleep at the same time. The results are awaited one after another. It doesn't matter which worker ends first, since all are needed.

A started task is a `cardio.Task`, named after its function: `cardio.Task<Worker>` for `worker`. [Starting tasks](await.md#starting-tasks) lists what you can do with one.

To stop at the first result, or after some time, put tasks into [`any` or `timeout`](waiting.md).

## Cancel

- **`h.cancel(mut cx)` stops a task at the wait where it is.** This happens right after the running task waits. A task that has ended by then keeps its result.
- **Its `defer`s run**, so a connection or channel handle that has one is closed.
- **It goes downwards.** Cancelling a task also cancels the tasks it started and never awaited.
- **When the first task ends, the tasks that are left are cancelled.**
- **Whoever awaits a cancelled task** gets the error `Cancelled`.

`h.id()` and `cx.me()` give a `TaskId`. It is a plain name: copy it freely, and use it with `cx.cancel(id)`, `cx.wake(id)` and `cx.is_live(id)`. The ID of a task that ended never names a newer one, so using an old ID does nothing.

## Wake

Cardio's own waits bring their task back when they are done. To pass values between tasks, use a [channel](channels.md). Only a [wait of your own](waiting.md#an-operation-of-your-own) for something else, such as a value in shared state, needs more: whoever changes the value must call `cx.wake(id)` with the waiting task's ID.

- **Waking twice before the task runs counts once.** Waking a task that has ended does nothing.
- **Tasks that just ran are preferred**, because their data is still in the CPU's caches, but a quarter of all runs go to those that have waited longest. So the order in which tasks run is not fixed: if one must come after another, await it or use a channel.

## Stuck

`run` fails with `Stuck` when tasks are left, none is ready, no timer is set, none waits for a socket, and no other thread has [blocking work](blocking.md) or a [channel handle](channels.md#other-threads). The program would otherwise hang forever. Look for a task that waits on a channel and holds its last sender, tasks that wait for each other, or a wait of your own without a wake arranged.

## Don't block

All tasks of a worker share its thread, so a blocking call or a long calculation holds up all of them. Give it to [another thread](blocking.md), or spread calculations over [several CPUs](workers.md). `cardio.run` and `async fn main` use one CPU.

## With step functions

[Step functions](steps.md#handles) shows the same program with a list of joins, what a `Handle` is, and the rules for steps.

Next: [Waiting](waiting.md)
