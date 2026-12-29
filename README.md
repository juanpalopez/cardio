# cardio

An async runtime for [Blood](https://github.com/anomalyco/blood): what Tokio does for Rust, written in plain Blood. One thread runs many thousands of waiting tasks. In `examples/timers`, 100,000 tasks sleep at once on one thread with 14 MB.

Early days: tasks, joins, timers, cancellation and waiting for several things at once work. Sockets, channels, several CPUs and the optional `await` translator are next. Needs Blood 0.0.26.

## A task is a step function

A step runs until it must wait, then returns `.Wait` with what it needs to go on. All tasks of a program are variants of one enum:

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

## The rules

- **Every waiting operation `x` is three functions.** `x(..)` creates it, `x_step(move state, mut cx)` advances it, and `x_cancel(move state, mut cx)` gives back what it holds. Your own operations follow the same shape and can be built from others.
- **Nothing is lost silently.** Waits and task handles are `linear`: the compiler refuses code that forgets one.
- **A handle ends in one of three ways:** `join` it for the result, `detach` it to let the task run on alone, or `cancel` it. `cx.spawn_detached` starts a task without a handle.
- **Cancelling goes downwards.** Cancelling a task that waits in a `join` cancels the joined task as well. When the first task ends, `run` cancels all that are left.
- **Every task ends exactly once:** either a step answers `.Done`, or `cancel` gets the task.
- **A step can be called early.** Look again at what you wait for; don't assume that it has happened.
- **Arrange a wake before you wait.** A timer, a join or `cx.wake` must bring the task back. When nothing can wake any task, `run` fails with `Stuck`.
- **Don't start tasks in a cancel function.** They would be cancelled in turn.
- **Keep a task's state in one struct**, as `Greeting` above. When an enum case holds a list or buffer beside a wait, file or socket, Blood 0.0.26 copies the list at every step.
- **Every ready task gets its turn.** Tasks that just ran are preferred, because their data is still in the CPU's caches, but a quarter of all runs go to those that have waited longest. So waking yourself doesn't mean that all others have run first: wait for them with a join or a wake.
- **Don't block in a step.** All tasks share the thread.

## Waiting for several things at once

| Write | It is done when | Result |
|---|---|---|
| `timeout(d, a)` | `a` ends, or `d` has passed: then it fails `TimedOut` | that of `a` |
| `any(a, b)` | the first of them ends | `.First(..)` or `.Second(..)` |
| `all(a, b)` | both are done, or one fails | `(a's, b's)` |
| `any_of(list)` | the first in the list ends | `(place, result)` |
| `all_of(list)` | all are done, or one fails | a list in the same order |

Each is a waiting operation like any other, so they can be put inside each other. Their `_step` and `_cancel` functions also take those of the waits inside. With `ask`, `ask_step` and `ask_cancel` for a question to one server, this asks two and takes the first answer:

```blood
fn either_step(move w: cardio.Any<Ask, Ask>, mut cx: cardio.Cx<Job, str>) -> cardio.Step<cardio.Any<Ask, Ask>, cardio.Either<str, str>> needs { std.sys.Clock } fails { NoAnswer } {
    cardio.any_step(move w, mut cx, ask_step, ask_cancel, ask_step, ask_cancel)?
}
fn either_cancel(move w: cardio.Any<Ask, Ask>, mut cx: cardio.Cx<Job, str>) { cardio.any_cancel(move w, mut cx, ask_cancel, ask_cancel) }
```

A time limit for both is then `cardio.timeout(std.time.millis(300), cardio.any(ask("a"), ask("b")))`, with `cardio.timeout_step(move w, mut cx, either_step, either_cancel)?` in the step. The whole program is in `examples/fastest`: 100,000 of these at once, with three timers each, take 27 MB.

- **What isn't needed any more is cancelled**, in the same step and exactly once: the slower wait in `any`, the late one in `timeout`, and the others in `all` when one fails. A cancelled `join` cancels its task.
- **Failures pass through with their types.** In `any`, a failure counts as the first to end.
- **When several are ready, the earlier one wins.** A wait that is done just as its time is up also wins.
- **Results of `all` can't be `linear`**, because they are dropped when the other wait fails. The compiler refuses them.
- **Generic functions need their types**: write `cardio.join_step<Job, str>`, or a closure.
- **A step function can't hand itself on** to one of these: Blood 0.0.26 doesn't link it.

## Tests

`blood test` runs under a virtual clock, so sleeping tasks take no real time. Your own tests can do the same with `std.sim.NetEnv`; `src/cardio_tests.blood` shows how.

    blood run --release timers.main -- 100000
    blood run --release fastest.main -- 100000
