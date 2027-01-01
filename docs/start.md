---
title: Getting started
description: "Add Cardio to a project, and a first program piece by piece."
order: 10
---

# Getting started

## Add Cardio

In a Blood package (`blood new app` makes one), with Blood 0.0.25 to 0.0.30:

```sh
blood pkg add github:juanpalopez/cardio@v0.2.0 --caps Clock,Net,Scheduler
```

This writes the version to `package.blood` and its exact commit to `package.lock`. To move to a newer version, run the command again with its tag; `blood pkg update` stays on the tag you chose. Until 1.0, a new middle number (0.1 to 0.2) can change the API: [What's new](changes.md) says what to do.

Cardio needs `Clock` for timers, `Net` for sockets and the kernel's poller, and `Scheduler` for the threads of [blocking work](blocking.md). `blood check` asks for all three, even if your program uses no sockets or threads. If your own `package.blood` lists `caps`, it must include them too.

## Get `async` and `await`

Blood itself has no `async` and `await`. Cardio comes with a translator that turns them into plain Blood. Run this in your package, once, and commit the file that it adds:

```sh
install -m 644 "$(blood pkg info cardio | sed -n 's/^ *cached: //p')/async.blood" .
```

`async.blood` is a short script that runs the translator of the Cardio version in `package.lock`, so it stays right when you update Cardio. Other computers and CI need only Blood: the first run fetches Cardio if needed and builds the translator, which takes a few seconds, and later runs start at once.

`blood` also reads `async.blood` as a part of your package. That is a problem in two cases: when your `package.blood` lists `caps`, and when other packages depend on yours. Then add this line to `package.blood`, which keeps it out:

```text
    unloaded: ["async.blood"]
```

If you'd rather not use a translator, write [step functions](steps.md) instead: Cardio itself needs nothing else.

## A first program

This starts two tasks that each sleep for 50 ms, and waits for both results. Put it in `main.ablood`. If your package has a `main.blood` from `blood new`, delete it, because the translator writes that file:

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
blood run async.blood -- run greet.main
```

It prints `hello, blood, hello, cardio` after 50 ms, not 100, because both tasks sleep at the same time.

## Piece by piece

**An `async fn` can wait.** Calling it does nothing yet: `await` runs it as part of the task that awaits, and `cx.spawn` starts it as a task of its own.

**`await cardio.sleep(..)` lets the other tasks run meanwhile.** All tasks of a program share one thread unless you ask for [more](workers.md), so a wait never costs a thread.

**`cx` is the event loop.** It is there in every `async fn` without being declared. You start and cancel tasks with it, and pass it on as `mut cx` where a function asks for it, as in `c.close(mut cx)`.

**`await a?` gives a task's result**, or fails with `cardio.Cancelled` when the task was cancelled. `main` says so after `fails`, as every function in Blood does. After `needs` stands which services it uses itself.

**The command writes `main.blood` beside `main.ablood`** and calls `blood run`. You can read that file, but change only the first one. [How the translator works](translation.md) explains what is in it. In a package with another name, use that name in `entry`, `namespace` and the command.

When `async fn main` ends, the tasks that are left are cancelled and the program ends.

Next: [Writing tasks with `await`](await.md)
