---
title: Getting started
description: "Add Cardio to a project, and a first program piece by piece."
order: 10
---

# Getting started

This page builds a program from step functions, which is what everything in Cardio comes down to. To write `async fn` and `await` instead, add Cardio as below and go on with [Writing tasks with `await`](await.md).

## Add Cardio

In a Blood package (`blood new app` makes one), with Blood 0.0.25 or 0.0.26:

```sh
blood pkg add github:juanpalopez/cardio@v0.1.0 --caps Clock,Net,Scheduler
```

This writes the version to `package.blood` and its exact commit to `package.lock`. To move to a newer version, run the command again with its tag; `blood pkg update` stays on the tag you chose. Until 1.0, a new middle number (0.1 to 0.2) can change the API.

Cardio needs `Clock` for timers, `Net` for sockets and the kernel's poller, and `Scheduler` for the threads of [blocking work](blocking.md). `blood check` asks for all three, even if your program uses no sockets or threads. If your own `package.blood` lists `caps`, it must include them too.

## A first program

This starts a task that sleeps for 50 ms, and waits for its result. Put it in `main.blood` and run `blood run`:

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

Next: [Writing tasks with `await`](await.md)
