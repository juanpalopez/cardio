---
title: Waiting
description: "Timers, time limits, waiting for several things at once, and operations of your own."
order: 30
---

# Waiting

`await` works on `async fn`s, on started tasks and on Cardio's waits. A wait such as `cardio.sleep(..)` is a value: it does nothing until you await it.

## Time

- `cardio.sleep(d)` waits for `d`, counted from the `await`. It never ends early.
- `cardio.sleep_until(due)` waits until `std.sys.Clock.now()` reaches `due`, in nanoseconds. For a steady rhythm, add the period to the last `due` instead of calling `sleep` again, so that delays don't add up.

Sockets have waits too, and so do channels and blocking work: see [Network](network.md), [Channels](channels.md) and [Blocking work](blocking.md).

## Several things at once

| Write | It is done when | Result |
|---|---|---|
| `timeout(d, a)` | `a` ends, or `d` has passed: then it fails `TimedOut` | that of `a` |
| `any(a, b)` | the first of them ends | `.First(..)` or `.Second(..)` |
| `all(a, b)` | both are done, or one fails | `(a's, b's)` |
| `any_of(list)` | the first in the list ends | `(place, result)` |
| `all_of(list)` | all are done, or one fails | a list in the same order |

Each takes waits, `async fn`s and started tasks, also inside each other. This asks two servers, takes the first answer and gives up after a time limit (`examples/guide/waiting.ablood`):

```blood
/// A question to a server. The sleep stands in for the network.
async fn ask(server: str, ms: i64) -> str needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(ms))
    "answer from $server"
}

/// Asks two servers, takes the first answer and gives up after `limit` ms.
pub async fn first_answer(limit: i64) -> str needs { std.sys.Clock } {
    match await cardio.timeout(std.time.millis(limit), cardio.any(ask("a", 80), ask("b", 40))) {
        .Ok(.First(text)) | .Ok(.Second(text)) => move text
        .Err(_) => "too late"
    }
}
```

What to expect:

- **What isn't needed any more is cancelled**, in the same step and exactly once: the slower wait in `any`, the late one in `timeout`, and the others in `all` when one fails. That holds for started tasks too.
- **Failures pass through with their types.** In `any`, a failure counts as the first to end.
- **When several are ready, the earlier one wins.** A wait that is done just as its time is up also wins.

## An operation of your own

An `async fn` is all you need to put waits together. Write a wait by hand if a function must be passed along, as for [blocking work](blocking.md), or if it waits for something Cardio doesn't know. It is a type and three functions: `ask` creates it, `ask_step` moves it on and answers `.Wait` or `.Done`, and `ask_cancel` gives back what it holds when nobody will step it again. `Ask` (`examples/steps/ask.blood`) stands for a question to a server; the sleep takes the network's place:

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

`await ask("a", 80)` works like any other wait, if its functions also take the loop's types as parameters: `ask_step<S: ?Discard, R>(move a: Ask, mut cx: cardio.Cx<S, R>)`, as in [Blocking work](blocking.md).

## Limits

- **`any_of` needs at least one wait.** An empty list stops the program. `all_of` with an empty list is done at once.
- **`any_of` and `all_of` look at their whole list at each step.** To wait for many thousands of things, give each its own task.
- **Results of `all` and `all_of` can't be `linear`**, because they are dropped when another wait fails. The compiler refuses them.

## With step functions

A state holds the wait, and `step` moves it on. The `_step` and `_cancel` functions of `timeout`, `any` and the others also take those of the waits inside:

| Function | Takes after `w` and `cx` |
|---|---|
| `timeout_step`, `any_of_step`, `all_of_step` | `step, cancel` |
| `any_step`, `all_step` | `a_step, a_cancel, b_step, b_cancel` |
| `timeout_cancel`, `any_of_cancel`, `all_of_cancel` | `cancel` |
| `any_cancel`, `all_cancel` | `a_cancel, b_cancel` |

This is the same program as above, with the `Ask` from the last section (`examples/steps/ask.blood`):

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

- **Generic functions need their types** when passed by name: write `cardio.join_step<Job, str>`, or a closure.
- **A step function can hand itself on** to one of these only from Blood 0.0.27 on. Older versions don't link it.
- A task can hold several waits at once.

Next: [Network](network.md)
