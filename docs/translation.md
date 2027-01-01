---
title: How the translator works
label: "How await works"
description: "What becomes of an async fn, step by step, and what runs when you run async.blood."
order: 16
---

# How the translator works

You can use [`await`](await.md) without knowing any of this. It helps when you read a translated file, look for a mistake, or want to know what a wait costs.

Blood can't pause a function in the middle. So the translator cuts each `async fn` at its waits, and writes a plain function that does one piece at a time and remembers where it was. Rust's compiler does the same with its `async fn`s. Here it happens before compiling, in a file that you can open.

## What happens when you run it

```sh
blood run async.blood -- run greet.main
```

1. **`async.blood` looks up your project's Cardio.** It asks `blood pkg info cardio` for the folder of the version in `package.lock`, and fetches it first if this computer doesn't have it yet.
2. **It runs the translator from that folder**, a script called `await.blood`. Blood compiles it the first time, which takes a few seconds, and keeps the result. So the translator always fits the library, and there is nothing to install or update.
3. **The translator reads the project**: every `.ablood` file in the folder and those below, and the headers of the functions in the `.blood` files.
4. **It writes a `.blood` file beside each `.ablood` file**, if that changed. If it refuses one line anywhere, it writes nothing at all.
5. **It calls `blood`** with the words after `--`, here `blood run greet.main`. From then on everything is plain Blood.

The compiler sees only the `.blood` files, and the program contains nothing of the translator. So people who only build or use your project don't need the translator.

## One function

This is a function of the program in [Getting started](start.md):

```blood
async fn hello(name: str) -> str needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(50))
    "hello, $name"
}
```

It becomes a type and three functions. The type says where the function can be, and what it keeps there:

```blood
pub linear enum Hello {
    B0 { name: str }
    W0 { kept_: HelloW0 }
}
pub linear struct HelloW0 { name: str, call_: cardio.Sleep }
fn hello(move name: str) -> Hello { .B0 { name: move name } }
```

`B0` is the beginning. `W0` is the wait for the sleep, with the sleep itself in `call_`, and `name`, because the code after the wait uses it. A variable that nothing uses after a wait isn't kept. `hello("blood")` only makes the first state, so calling an `async fn` does nothing yet.

`hello_step` goes on from any of these states until it must wait or is done:

```blood
    loop {
        match move st_ {
            .B0 { name } => {
                let call_ = cardio.sleep(std.time.millis(50))
                st_ = .W0 { kept_: HelloW0 { name: move name, call_: move call_ } }
            }
            .W0 { kept_ } => {
                let HelloW0 { name, call_ } = move kept_
                match cardio.sleep_step(move call_, mut cx) {
                    .Wait(call_) => { return .Wait(.W0 { kept_: HelloW0 { name: move name, call_: move call_ } }) }
                    .Done(_) => {
                        let out_: str = "hello, $name"
                        return .Done(move out_)
                    }
                }
            }
        }
    }
```

On `.Wait` it returns its state to the event loop, and the thread is free for other tasks. When the sleep is over, the loop calls `hello_step` again with that state. So a waiting task is one value of this type, and needs no thread and no stack.

`hello_cancel` is for a task that is given up while it waits. It gives up the wait inside:

```blood
fn hello_cancel<S_: std.Storable + ?Discard, R_: std.Storable>(move state_: Hello, mut cx: cardio.Cx<S_, R_>) {
    match move state_ {
        .B0 { .. } => {}
        .W0 { kept_ } => { let HelloW0 { call_, .. } = move kept_; cardio.sleep_cancel(move call_, mut cx) }
    }
}
```

An `await` of another `async fn` works the same way: its state is in `call_`, and its `_step` and `_cancel` are called. Names that end in `_` come from the translator.

## Loops and `defer`

A loop with a wait inside gets a state for its start, which the code after the last wait goes back to. In [the echo server](await.md#a-server), that is `B1`:

```blood
pub linear enum Echo {
    B0 { c: cardio.Conn }
    B1 { kept_: EchoB1 }
    W2 { kept_: EchoW2 }
    W10 { kept_: EchoW10 }
}
```

`W2` waits for data and `W10` until it is sent. The numbers only tell the states apart.

The function has a `defer c.close(mut cx)`. The translator writes that call wherever the function can end: before each `return`, and for each state in `echo_cancel`.

```blood
        .W2 { kept_ } => { let EchoW2 { c, call_ } = move kept_; cardio.timeout_cancel(move call_, mut cx, cardio.read_cancel<S_, R_>); c.close(mut cx) }
```

If you forget a `defer`, Blood refuses the translated file, because a connection is `linear` and may not just disappear. All of Blood's checks apply to the translation as to any other code.

## Tasks and `main`

The event loop holds tasks of one type. So the translator looks for every `async fn` that is started with `cx.spawn` and puts them into one enum, `AsyncTask`. What they give goes into another, `AsyncResult`. They are at the end of the file with `async fn main`:

```blood
pub linear enum AsyncTask {
    Hello { w: Hello }
    AsyncMain { w: AsyncMain }
}
```

| You write | It becomes |
|---|---|
| `cx.spawn(hello("blood"))` | `start_hello(mut cx, hello("blood"))`, which puts the state into `AsyncTask` and gives a `cardio.Task<Hello>` |
| `await a?` on a started task | A wait for the task's result, with `hello_task_step` |
| `async fn main` | An `async fn` like the others, `async_main`, and a plain `main` that gives it to `cardio.run` |
| `cardio.run(hello("you"))` in a test | `run_hello(hello("you"))` |

`async_step` and `async_cancel` are the two functions that the event loop calls. They pass each task on to its own. Without the translator [you write these yourself](steps.md).

## Where mistakes are shown

There are two kinds, and both name the line in your `.ablood` file.

The translator refuses what it can't translate:

```text
main.ablood:10: start a call of an `async fn` here: `cx.spawn(echo(..))`. To start something else, put it in an `async fn`
```

Everything else is found by Blood, in the translated file. The translator passes its messages on with the place they came from. This is `cardio.sleep(50)`:

```text
[check] rejected type_mismatch: expected `std.time.Duration`, found `u64` (app.hello_step) at main.ablood:5:24 (expr 9)
  --> main.ablood:5:24
   |
5 |     await cardio.sleep(50)
  hint: make a `std.time.Duration` with `std.time.millis(20)`, `std.time.seconds(2)` or `std.time.nanos(500)`
```

If you call `blood` yourself, messages point at the `.blood` file instead. There, a comment such as `// From line 4.` stands above each function.

## What it doesn't know

The translator reads your code line by line, and isn't a second compiler. It knows the types that stand in function headers and on `let`s, and works out simple ones from those. To keep a value across a wait it has to write its type down, so now and then it asks you for a `let name: Type = ..`. What it isn't sure of, it refuses rather than guesses. [Limits](await.md#limits) lists what comes up most.

## In Git and CI

Commit `async.blood`, the `.ablood` files and the `.blood` files. In CI, check that nobody forgot to translate, and then use Blood as always:

```sh
blood run async.blood -- --check
blood test
```

`--check` writes nothing. It names each translation that is missing or old, and then fails. After an update of Cardio, run `blood run async.blood` once, because a newer translator may write the same code differently.

Next: [Tasks](tasks.md)
