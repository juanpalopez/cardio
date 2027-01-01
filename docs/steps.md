---
title: Step functions
description: "Write tasks without the translator: the enum of all tasks, its step and its cancel."
order: 66
---

# Step functions

This is what everything in Cardio comes down to, and what [the translator](translation.md) writes for you. Write it yourself if you don't want a translator in your project, or for a [wait of your own](waiting.md#an-operation-of-your-own). It is more code, but plain Blood, and it runs the same way.

A step runs until it must wait, then returns `.Wait` with what it needs to go on. All tasks of a program are variants of one enum. This program (`examples/steps/hello.blood`) starts a task that sleeps for 50 ms, and waits for its result:

```blood
namespace app

pub enum Job {
    Greet { g: Greeting }
    Main { wait: Option<cardio.Join> }
}

linear struct Greeting { name: str, nap: cardio.Sleep }

fn step(move job: Job, mut cx: cardio.Cx<Job, str>) -> cardio.Step<Job, str> needs { std.sys.Clock } {
    match move job {
        .Greet { g } => {
            let Greeting { name, nap } = move g
            match cardio.sleep_step(move nap, mut cx) {
                .Wait(nap) => .Wait(.Greet { g: Greeting { name: move name, nap: move nap } })
                .Done(_) => .Done("hello, $name")
            }
        }
        .Main { wait } => {
            let w = match move wait {
                .Some(w) => move w
                .None => cardio.join(cx.spawn(.Greet { g: Greeting { name: "blood", nap: cardio.sleep(std.time.millis(50)) } }))
            }
            match try cardio.join_step(move w, mut cx) {
                .Ok(.Wait(w)) => .Wait(.Main { wait: .Some(move w) })
                .Ok(.Done(text)) => .Done(move text)
                .Err(_) => .Done("nobody there")
            }
        }
    }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, str>) {
    match move job {
        .Greet { g } => { let Greeting { nap, .. } = move g; cardio.sleep_cancel(move nap, mut cx) }
        .Main { wait } => match move wait { .Some(w) => cardio.join_cancel(move w, mut cx), .None => () }
    }
}

pub fn main() needs { std.sys.Poll, std.sys.Clock, std.sys.Stdio } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let text = cardio.run(
        Job.Main { wait: .None },
        { move j, mut cx => step(move j, mut cx) },
        { move j, mut cx => cancel(move j, mut cx) },
    )?
    std.sys.Stdio.write_out("$text\n")?
}
```

It prints `hello, blood`.

## Piece by piece

**`Job` is every kind of task in the program**, and what each keeps while it waits. The first type argument of `cardio.Cx` and `cardio.Step` is this enum, the second is what tasks result in, here `str`.

**`step` moves one task forward.** It gets the task's state and returns one of two answers:

- `.Wait(state)`: the task must wait. Cardio keeps the state and calls `step` with it again later.
- `.Done(result)`: the task has ended.

**A wait is a value that you step too.** `cardio.sleep(..)` only creates one. `cardio.sleep_step` starts the timer at the first call and answers `.Wait` or `.Done` like your own step does. On `.Wait`, put the wait back into your state.

**`Main` starts the other task on its first step**, when `wait` is still `.None`. `cx.spawn` returns a handle, `cardio.join` makes a wait from it, and `cardio.join_step` gives the result, or fails `Cancelled` when the task was cancelled.

**`cancel` gives back what a task holds** when it will not be stepped again. Every wait `x` has an `x_cancel` for this. The compiler refuses a program that forgets a wait.

**`cardio.run` runs the first task and all that it starts**, on the current thread, and returns the first task's result. It can fail with:

| Error | Meaning |
|---|---|
| `std.sys.IoError` | The kernel's poller failed |
| `cardio.Cancelled` | The first task was cancelled |
| `cardio.Stuck` | Tasks are left, but nothing can wake one ([why](tasks.md#stuck)) |

## Every wait is three functions

| Function | What it does |
|---|---|
| `x(..)` | Creates the wait and does nothing else |
| `x_step(move w, mut cx)` | Advances it: `.Wait(w)` or `.Done(result)` |
| `x_cancel(move w, mut cx)` | Gives back what it holds when nobody will step it again |

A wait must be stepped until it is done or has failed, or be cancelled. The compiler refuses code that loses one. A wait on a socket or a channel doesn't take it, it only names it, so a state holds both.

## Handles

`cx.spawn(task)` returns a `Handle`. The new task first runs after the current step has returned. A handle is `linear`, so you must end it in one of three ways:

| Write | What happens |
|---|---|
| `cardio.join(move h)` | A wait for the task's result |
| `h.detach(mut cx)` | The task runs on alone and its result is dropped |
| `h.cancel(mut cx)` | The task is cancelled |

`cx.spawn_detached(task)` starts a task without a handle, and `cx.spawn_detached_on(worker, task)` does so on another [worker](workers.md).

This program (`examples/steps/crew.blood`) starts many workers and adds up their results:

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

## Rules for steps

- **A step can be called early**, for example when a task holds several waits. Look again at what you wait for; don't assume that it has happened.
- **Before a step answers `.Wait`, something must be able to bring its task back.** Cardio's own waits take care of that. For anything else, see [Wake](tasks.md#wake).
- **To let others run in the middle of long work**, call `cx.wake(cx.me())` and answer `.Wait`.
- **Cancelling a task calls your `cancel` function** with its state, instead of its next step. Don't start tasks there: they are cancelled in turn, so one that always starts another never lets `run` return.
- **Keep a task's state in one struct**, as `Collected` above. When an enum case holds a list or buffer beside a wait, Blood can copy the list at every step.
- **The step and cancel closures given to `run` can't both change the same local.** Share it in a `Shared` mutex if they must.

## The other pages with step functions

Each page shows `async fn`s first and the same with step functions at its end: [several waits at once](waiting.md#with-step-functions), [an echo server](network.md#with-step-functions), [channels](channels.md#with-step-functions), [blocking work](blocking.md#with-step-functions), [several CPUs](workers.md#with-step-functions), [libraries](libraries.md#with-step-functions) and [tests](testing.md#with-step-functions).

Next: [Testing](testing.md)
