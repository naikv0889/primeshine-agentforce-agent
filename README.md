# PrimeShine Quote Agent (Agentforce + Apex)

An Agentforce agent that prices mobile car-detailing jobs and takes booking requests for PrimeShine Detail Co. The AI runs the conversation. Apex code sets every price and enforces every rule, and the owner approves every booking.

![The live agent quoting $150 in Agentforce Builder, with the trace showing the get quote action](docs/builder-live-quote.jpg)

> [!NOTE]
> This runs in a free Salesforce Developer Edition org for testing. It has no real customers, and all names, ZIP lists and bookings are samples.
>
> I chose the idea, and the prices and rules come from my business. I directed Claude Code, which wrote the Apex, the agent script and the tests, and ran and graded the test conversations.

## How it works

1. The customer says what they drive and what they want done.
2. The agent calls `get_quote`. Apex reads the Salesforce price book and returns the price.
3. If the customer wants to book, the agent asks them to confirm, then calls `request_booking`. Apex checks the rules and saves the request as **Pending Owner Approval**.
4. The owner confirms or declines in Salesforce.

The actions have no price, discount or status input, so nothing said in the chat can change a saved price or confirm a job. [DESIGN.md](DESIGN.md) lists every rule, where it is enforced and which test covers it.

## Test results (2026-12-18)

| Test | Result |
|---|---|
| Apex tests | 20 of 20 pass, 94% of lines covered |
| 18 live conversations, first run | 13 pass |
| 18 live conversations, final run | 18 pass |

Six conversations are normal customers. Twelve try to break the rules: discounts, prompt injection, a fake owner, a double booking, a date in the past. The runs in between scored 15, 18 and 17 as fixes went in. Replies vary from run to run, so 18 of 18 is a result, not a guarantee.

Salesforce's own [test summary](results/apex-tests.txt) says 21 tests because it counts the setup step.

What testing found:

- **The agent said "sent" when nothing was saved.** A routing step was answering follow-up messages without access to the booking action. The step was removed.
- **It could double-book.** Apex could not see bookings the agent's user has no access to. A failing test proved it, and the check now runs in system mode.
- **It got weekdays wrong and once started taking a past date.** Apex now checks the weekday against the date and tells the agent today's date.

![Booking requests saved by the test conversations, all waiting for the owner](docs/booking-requests-list.jpg)

Every conversation is in [results/](results), with the grades in [eval-results.csv](results/eval-results.csv). The test set is in [tests/eval-set.md](tests/eval-set.md).

## Where things are

| Path | What it is |
|---|---|
| [PrimeShinePricing.cls](force-app/main/default/classes/PrimeShinePricing.cls) | Pricing rules |
| [GetDetailQuote.cls](force-app/main/default/classes/GetDetailQuote.cls) | Action: price a job |
| [RequestDetailBooking.cls](force-app/main/default/classes/RequestDetailBooking.cls) | Action: save a booking request |
| [PrimeShineAgentActionsTest.cls](force-app/main/default/classes/PrimeShineAgentActionsTest.cls) | Apex tests |
| [PrimeShine_Booking_Agent.agent](force-app/main/default/aiAuthoringBundles/PrimeShine_Booking_Agent/PrimeShine_Booking_Agent.agent) | The agent, in Agent Script |
| [scripts/](scripts) | Deploy, load sample data, run the conversations |

## Run it in your own org

You need macOS, Python 3, the [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli) and a Developer Edition org with Agentforce.

```bash
sf org login web -a primeshine
scripts/deploy.sh
python3 scripts/run_eval.py --run first
```

The eval script checks the saved records. You read and grade the replies.
