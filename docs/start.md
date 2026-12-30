---
title: Getting started
description: "Add Cardio to a project, and a first program piece by piece."
order: 10
---

# Getting started

## Add Cardio

In a Blood package (`blood new app` makes one), with Blood 0.0.25 or 0.0.26:

```sh
blood pkg add github:juanpalopez/cardio@v0.1.0 --caps Clock,Net,Scheduler
```

This writes the version to `package.blood` and its exact commit to `package.lock`. To move to a newer version, run the command again with its tag; `blood pkg update` stays on the tag you chose. Until 1.0, a new middle number (0.1 to 0.2) can change the API.

Cardio needs `Clock` for timers, `Net` for sockets and the kernel's poller, and `Scheduler` for the threads of [blocking work](blocking.md). `blood check` asks for all three, even if your program uses no sockets or threads. If your own `package.blood` lists `caps`, it must include them too.

## Get `cardio-await`

Blood itself has no `async` and `await`. Cardio comes with a translator that turns them into plain Blood. Run this in your package, once on each computer, to make it a command:

```sh
blood pkg fetch && sh "$(blood pkg info cardio | sed -n 's/^ *cached: //p')/install-await.sh"
```

It puts `cardio-await` beside `blood`, or in `~/.local/bin` if that folder can't be written to. In each project the command uses the translator of the Cardio version in `package.lock`. It builds it from source at the first run, which takes a few seconds, and keeps it in `~/.cache/cardio-await`. So after `blood pkg update cardio` there is nothing to install again.

If you'd rather not use a translator, write [step functions](steps.md) instead: Cardio itself needs nothing else.

## A first program

This starts two tasks that each sleep for 50 ms, and waits for both results. Put it in `main.ablood`. If your package has a `main.blood` from `blood new`, delete it, because `cardio-await` writes that file:

```blood
namespace greet

async fn hello(name: str) -> str needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(50))
    "hello, $name"
}

async fn main() needs { std.sys.Stdio } fails { cardio.Cancelled, std.sys.IoError } {
    let a = cx.spawn(hello("blood"))
    let b = cx.spawn(hello("cardio"))
    std.sys.Stdio.write_out("${await a?}, ${await b?}\n")?
}
```

Then run it. The name before `.main` is the namespace:

```sh
cardio-await run greet.main
```

It prints `hello, blood, hello, cardio` after 50 ms, not 100, because both tasks sleep at the same time.

## Piece by piece

**An `async fn` can wait.** Calling it does nothing yet: `await` runs it as part of the task that awaits, and `cx.spawn` starts it as a task of its own.

**`await cardio.sleep(..)` lets the other tasks run meanwhile.** All tasks of a program share one thread unless you ask for [more](workers.md), so a wait never costs a thread.

**`cx` is the event loop.** It is there in every `async fn` without being declared. You start and cancel tasks with it, and pass it on as `mut cx` where a function asks for it, as in `c.close(mut cx)`.

**`await a?` gives a task's result**, or fails with `cardio.Cancelled` when the task was cancelled. `main` says so after `fails`, as every function in Blood does. After `needs` stands which services it uses itself.

**`cardio-await run` writes `main.blood` beside `main.ablood`** and calls `blood run`. You can read that file, but change only the first one. In a package with another name, use that name in `entry`, `namespace` and the command.

When `async fn main` ends, the tasks that are left are cancelled and the program ends.

Next: [Writing tasks with `await`](await.md)
