---
title: Waiting
description: "Timers, time limits, waiting for several things at once, and operations of your own."
order: 30
---

# Waiting

Every waiting operation `x` is three functions:

| Function | What it does |
|---|---|
| `x(..)` | Creates the wait and does nothing else |
| `x_step(move w, mut cx)` | Advances it: `.Wait(w)` or `.Done(result)` |
| `x_cancel(move w, mut cx)` | Gives back what it holds when nobody will step it again |

A wait must be stepped until it is done or has failed, or be cancelled. The compiler refuses code that loses one.

## Time

- `cardio.sleep(d)` waits for `d`, counted from its first step. It never ends early.
- `cardio.sleep_until(due)` waits until `std.sys.Clock.now()` reaches `due`, in nanoseconds. For a steady rhythm, add the period to the last `due` instead of calling `sleep` again, so that delays don't add up.

A task can hold several timers at once.

Sockets have waits too, and so do channels and blocking work: see [Network](network.md), [Channels](channels.md) and [Blocking work](blocking.md).

## Several things at once

| Write | It is done when | Result |
|---|---|---|
| `timeout(d, a)` | `a` ends, or `d` has passed: then it fails `TimedOut` | that of `a` |
| `any(a, b)` | the first of them ends | `.First(..)` or `.Second(..)` |
| `all(a, b)` | both are done, or one fails | `(a's, b's)` |
| `any_of(list)` | the first in the list ends | `(place, result)` |
| `all_of(list)` | all are done, or one fails | a list in the same order |

These are waits like any other, so you can put them inside each other. Their `_step` and `_cancel` functions also take those of the waits inside:

| Function | Takes after `w` and `cx` |
|---|---|
| `timeout_step`, `any_of_step`, `all_of_step` | `step, cancel` |
| `any_step`, `all_step` | `a_step, a_cancel, b_step, b_cancel` |
| `timeout_cancel`, `any_of_cancel`, `all_of_cancel` | `cancel` |
| `any_cancel`, `all_cancel` | `a_cancel, b_cancel` |

What to expect:

- **What isn't needed any more is cancelled**, in the same step and exactly once: the slower wait in `any`, the late one in `timeout`, and the others in `all` when one fails. A cancelled `join` cancels its task.
- **Failures pass through with their types.** In `any`, a failure counts as the first to end.
- **When several are ready, the earlier one wins.** A wait that is done just as its time is up also wins.

## An operation of your own

Write the same three functions, built from other waits. `Ask` (`examples/docs/ask.blood`) stands for a question to a server; the sleep takes the network's place:

```blood
/// A question to a server. The sleep stands in for the network.
pub linear struct Ask { priv server: str, priv nap: cardio.Sleep }

fn ask(server: str, ms: i64) -> Ask { Ask { server: server.clone(), nap: cardio.sleep(std.time.millis(ms)) } }

fn ask_step(move a: Ask, mut cx: cardio.Cx<Job, str>) -> cardio.Step<Ask, str> needs { std.sys.Clock } {
    let Ask { server, nap } = move a
    match cardio.sleep_step(move nap, mut cx) {
        .Wait(nap) => .Wait(Ask { server: move server, nap: move nap })
        .Done(_) => .Done("answer from $server")
    }
}

fn ask_cancel(move a: Ask, mut cx: cardio.Cx<Job, str>) {
    let Ask { nap, .. } = move a
    cardio.sleep_cancel(move nap, mut cx)
}
```

Now it works with everything above. This asks two servers, takes the first answer and gives up after a time limit:

```blood
/// Two servers, whichever answers first.
fn either_step(move w: cardio.Any<Ask, Ask>, mut cx: cardio.Cx<Job, str>) -> cardio.Step<cardio.Any<Ask, Ask>, cardio.Either<str, str>> needs { std.sys.Clock } {
    cardio.any_step(move w, mut cx, ask_step, ask_cancel, ask_step, ask_cancel)
}

fn either_cancel(move w: cardio.Any<Ask, Ask>, mut cx: cardio.Cx<Job, str>) {
    cardio.any_cancel(move w, mut cx, ask_cancel, ask_cancel)
}

pub linear enum Job { Asking { w: cardio.Timeout<cardio.Any<Ask, Ask>> } }

fn start(ms: i64) -> Job {
    .Asking(cardio.timeout(std.time.millis(ms), cardio.any(ask("a", 80), ask("b", 40))))
}

fn step(move job: Job, mut cx: cardio.Cx<Job, str>) -> cardio.Step<Job, str> needs { std.sys.Clock } {
    match move job {
        .Asking(w) => asking(move w, mut cx) catch { cardio.TimedOut { .. } => .Done("too late") }
    }
}

fn asking(move wait: cardio.Timeout<cardio.Any<Ask, Ask>>, mut cx: cardio.Cx<Job, str>) -> cardio.Step<Job, str> needs { std.sys.Clock } fails { cardio.TimedOut } {
    match move cardio.timeout_step(move wait, mut cx, either_step, either_cancel)? {
        .Wait(w) => .Wait(.Asking(move w))
        .Done(.First(text)) | .Done(.Second(text)) => .Done(move text)
    }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, str>) {
    match move job { .Asking(w) => cardio.timeout_cancel(move w, mut cx, either_cancel) }
}
```

`either_step` and `either_cancel` give the inner `any` the usual shape, so that `timeout_step` can take them by name.

## Limits

- **`any_of` needs at least one wait.** An empty list stops the program. `all_of` with an empty list is done at once.
- **`any_of` and `all_of` look at their whole list at each step.** To wait for many thousands of things, give each its own task.
- **Results of `all` and `all_of` can't be `linear`**, because they are dropped when another wait fails. The compiler refuses them.
- **Generic functions need their types** when passed by name: write `cardio.join_step<Job, str>`, or a closure.
- **A step function can't hand itself on** to one of these: Blood 0.0.26 doesn't link it.

Next: [Network](network.md)
