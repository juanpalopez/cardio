---
title: Tasks
description: "Start, join, cancel and wake tasks, and the rules for steps."
order: 20
---

# Tasks

## Start and join

`cx.spawn(task)` starts a task and returns a `Handle`. The new task first runs after the current step has returned. A handle is `linear`, so you must end it in one of three ways:

| Write | What happens |
|---|---|
| `cardio.join(move h)` | A wait for the task's result |
| `h.detach(mut cx)` | The task runs on alone and its result is dropped |
| `h.cancel(mut cx)` | The task is cancelled |

`cx.spawn_detached(task)` starts a task without a handle.

This program (`examples/docs/crew.blood`) starts many workers and adds up their results:

```blood
pub enum Job {
    Start { n: u64 }
    Collect { c: Collected }
    Worker { id: u64, nap: cardio.Sleep }
}

linear struct Collected { waits: Vec<cardio.Join>, sum: u64 }

fn step(move job: Job, mut cx: cardio.Cx<Job, u64>) -> cardio.Step<Job, u64> needs { std.sys.Clock } {
    match move job {
        .Start { n } => {
            let waits = Vec.new_linear<cardio.Join>()
            for id in 0..n {
                let h = cx.spawn(.Worker { id, nap: cardio.sleep(std.time.millis(20)) })
                waits.push_linear(cardio.join(move h))
            }
            collect(Collected { waits: move waits, sum: 0 }, mut cx)
        }
        .Collect { c } => collect(move c, mut cx)
        .Worker { id, nap } => match cardio.sleep_step(move nap, mut cx) {
            .Wait(nap) => .Wait(.Worker { id, nap: move nap })
            .Done(_) => .Done(id)
        }
    }
}

/// Takes results until one isn't there yet. The join it waits on wakes this task.
fn collect(move c: Collected, mut cx: cardio.Cx<Job, u64>) -> cardio.Step<Job, u64> {
    let Collected { waits, sum } = move c
    while (try waits.pop_linear()) is .Ok(w) {
        match try cardio.join_step(move w, mut cx) {
            .Ok(.Done(id)) => { sum += id }
            .Ok(.Wait(w)) => {
                waits.push_linear(move w)
                return .Wait(.Collect { c: Collected { waits: move waits, sum } })
            }
            .Err(_) => () // that worker was cancelled
        }
    }
    drop_all(move waits, mut cx)
    .Done(sum)
}
```

The helper `drop_all` cancels the joins that are left in the list; a linear list can't just be dropped, even when it is empty:

```blood
fn drop_all(move waits: Vec<cardio.Join>, mut cx: cardio.Cx<Job, u64>) {
    for w in move waits { cardio.join_cancel(move w, mut cx) }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, u64>) {
    match move job {
        .Start { .. } => ()
        .Collect { c } => { let Collected { waits, .. } = move c; drop_all(move waits, mut cx) }
        .Worker { nap, .. } => cardio.sleep_cancel(move nap, mut cx)
    }
}
```

The main task steps the joins one after another. It doesn't matter which worker ends first, since it needs them all.

## Cancel

- **Cancelling a task calls your `cancel` function** with its state, instead of its next step. This happens right after the running step returns. A task that has ended by then keeps its result.
- **It goes downwards.** Cancelling a task that waits in a `join` cancels the joined task as well. Detach a task that should live longer than the one that started it.
- **When the first task ends, `run` cancels all that are left**, detached ones too.
- **Whoever joins a cancelled task** gets the error `Cancelled`.
- **Don't start tasks in `cancel`.** They are cancelled in turn, so one that always starts another never lets `run` return.

`h.id()`, `cx.me()` and `cx.spawn_detached` give a `TaskId`. It is a plain name: copy it freely, and use it with `cx.cancel(id)`, `cx.wake(id)` and `cx.is_live(id)`. The ID of a task that ended never names a newer one, so using an old ID does nothing.

## Wake

Before a step answers `.Wait`, something must be able to bring its task back. Cardio's own waits take care of that. To pass values between tasks, use a [channel](channels.md). If you wait for something else, such as a value in shared state, whoever changes it must call `cx.wake(id)` with the waiting task's ID.

- **A step can be called early**, for example when a task holds several waits. Look again at what you wait for; don't assume that it has happened.
- **Waking twice before the task runs counts once.** Waking a task that has ended does nothing.
- **To let others run in the middle of long work**, call `cx.wake(cx.me())` and answer `.Wait`. Tasks that just ran are preferred, because their data is still in the CPU's caches, but a quarter of all runs go to those that have waited longest. So this doesn't mean that all others have run first: if you need that, wait for them with a join or a wake.

## Stuck

`run` fails with `Stuck` when tasks are left, none is ready, no timer is set, none waits for a socket, and no other thread has [blocking work](blocking.md) or a [channel handle](channels.md#other-threads). The program would otherwise hang forever. Look for a step that answers `.Wait` without a wake arranged, a task that joins itself, or a task that waits on a channel and holds its last sender.

## Rules for steps

`run` uses one CPU. To use more, see [Several CPUs](workers.md).

- **Don't block.** All tasks of a worker share its thread, so a blocking call or a long calculation holds up all of them. Give it to [another thread](blocking.md).
- **Keep a task's state in one struct**, as `Collected` above. When an enum case holds a list or buffer beside a wait, Blood 0.0.26 copies the list at every step.
- **The step and cancel closures given to `run` can't both change the same local.** Share it in a `Shared` mutex if they must.

Next: [Waiting](waiting.md)
