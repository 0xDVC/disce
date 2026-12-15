# State machine models

TLA+ models of the parts of Disce where an ordering of steps, not one function, decides what happens. Each one
describes what the code does now, and TLC checks every state it can reach against the rules it must keep. Change
the code they describe, and change the model with it.

| Model | Code | What must hold |
| --- | --- | --- |
| `ReadAgainOffer` | `ReaderModel.offerAgain()` and the steps that call it | An offer at the page's foot rests on reading already in the log, taking it opens practice on its question, and it stays until he takes it, puts it off, or opens practice. |
| `Retests` | `Practice.reload` and `Practice.answer` | Questions asked again after rereading never send him back to the book a second time, with or without a model to grade them. |

## Running them

TLC needs Java 11 or newer and `tla2tools.jar` from
[the TLA+ releases](https://github.com/tlaplus/tlaplus/releases/latest). From this folder:

```sh
java -cp tla2tools.jar tlc2.TLC -metadir /tmp/tlc -config ReadAgainOffer.cfg ReadAgainOffer.tla
java -cp tla2tools.jar tlc2.TLC -metadir /tmp/tlc -config Retests.cfg Retests.tla
```

Each should end with "Model checking completed. No error has been found." A broken rule prints its name and the
steps that reach it. `-metadir` keeps TLC's working files out of the repository.
