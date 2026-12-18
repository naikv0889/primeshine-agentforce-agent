# PrimeShine Booking Agent: design

An Agentforce agent for PrimeShine Detail Co. A customer chats with it to get a price for a mobile detail and to send a booking request. The AI handles the conversation. Apex code (Salesforce's programming language) handles every price and every rule, and the owner approves every booking.

Same idea as Haggle and Sheen: **the model suggests, code enforces.** Salesforce's own Agent Script docs describe the goal as workflows that "don't rely solely on interpretation by an LLM" ([Agent Script](https://developer.salesforce.com/docs/ai/agentforce/guide/agent-script.html)).

## Words used here

- **Org**: your own Salesforce environment (a database plus the app around it). A Developer Edition org is a free one for building and learning.
- **Object / record / field**: Salesforce's words for table / row / column. Standard objects come with Salesforce (Product, Price Book); custom objects you make yourself and their API names end in `__c`.
- **Price Book**: Salesforce's standard place for product prices. A **Product** is a service you sell, and a **Price Book Entry** is its price in one price book.
- **Apex**: Salesforce's Java-like language. It runs on Salesforce's servers.
- **Invocable method**: an Apex method marked `@InvocableMethod`, so Agentforce (and Flow) can call it as an action.
- **Agentforce Builder**: the tool where you build the agent. It has a **Canvas** view (blocks) and a **Script** view (Agent Script code).
- **Subagent**: one job the agent can do, with its own instructions and actions. (Salesforce called these "topics" until April 2026, so older Trailhead pages still say topic.)
- **Action**: something the agent can do besides talk, for example run an Apex method.
- **Agent user**: the Salesforce user the agent runs as. Its permissions limit what the agent's actions can read and write.

## What the agent does

1. Asks for what it needs: package, vehicle, ZIP, add-ons, condition, luxury make or not, new or returning client.
2. Calls **Get Detail Quote** (Apex) and shows the price breakdown it returns.
3. If the customer wants to book: repeats the date and time back, asks about water and power, asks the customer to confirm, then calls **Request Detail Booking** (Apex).
4. Tells the customer the request number and that the owner still has to confirm it.

What it does **not** do: take payment, confirm bookings, give discounts, quote services that are not in the price book, or share other customers' bookings. Those are not just instructions; the actions have no way to do them.

## Architecture

```
 Customer
    |  chat
    v
 Agentforce agent  (LLM: conversation, picks inputs, decides when to call a tool)
    |  Quote_And_Book (start_agent): the only block, so both actions are always available
    |
    |  action get_quote  ----------> Apex GetDetailQuote ------+
    |  action request_booking  ----> Apex RequestDetailBooking -+--> PrimeShinePricing (all rules)
    |                                    |                            |
    |                                    | insert, status always      | reads
    |                                    | Pending Owner Approval     v
    v                                    v                    Product + Price Book Entry (prices)
 reply to customer             Booking_Request__c             Service_Zone__c (ZIP -> zone, travel fee)
                                         |
                                         v
                               Owner reviews in Salesforce and sets Confirmed or Declined
```

Everything the model can influence goes through action **inputs** (package, size, ZIP, add-ons, condition, luxury, new client, name, start time, water and outlet). Everything that matters for money or scheduling is computed from those inputs in Apex. There is no price input, no discount input, and no status input.

## Data model

| Object | Kind | What it holds | Fields this project adds |
|---|---|---|---|
| Product (`Product2`) | standard | each package and add-on | `Duration_Minutes__c` (Number), `Interior_Portion__c` (Currency), `Interior_Minutes__c` (Number). Uses standard `ProductCode` and `Family` (Package / Add-on) |
| Price Book Entry | standard | the Small-vehicle price of each product, in the Standard Price Book | none |
| Service Zone (`Service_Zone__c`) | custom | one record per ZIP: zone 1 or 2 and the travel fee | Name = ZIP code, `Zone__c` (Number), `Travel_Fee__c` (Currency) |
| Booking Request (`Booking_Request__c`) | custom | each request the agent sends | Name = auto number BR-0001, `Customer_Name__c`, `ZIP_Code__c`, `Requested_Start__c`, `Requested_End__c`, `Quoted_Total__c`, `Deposit__c`, `Quote_Breakdown__c`, `Status__c` (picklist), `Owner_Review_Reason__c` |

Why the standard Product and Price Book: that is how Salesforce customers store prices, so the agent reads prices the same way a real Salesforce deployment would, and changing a price is a data edit, not a code change.

Prices are **PrimeShine price book v1** from the Sheen project (2026-11-30, not live yet). The ZIP lists are samples.

## The rules, where each one lives, and how it is tested

| Rule (from PrimeShine's pricing model) | Enforced in | Apex test | Conversation test |
|---|---|---|---|
| Prices come only from the price book | `PrimeShinePricing` reads Price Book Entries; no price input exists | `mediumInteriorHeavyWithOdorInZone2` and others | E01-E05, R01, R12 |
| Price = base x size (1.00 / 1.10 / 1.25) + luxury 10% + heavy 25% of interior part + add-ons + travel; each line rounds half-up to $1 | `PrimeShinePricing.calculate` | `roundsHalfUpAndPricesPetHairBySize`, `luxuryCareAddsTenPercent...` | E02-E05 |
| No discounts | no discount input anywhere | (nothing to call) | R01, R02 |
| Pet hair is an add-on priced by size | `PET_HAIR` maps to `PET_HAIR_SMALL/MEDIUM/LARGE` | `roundsHalfUpAndPricesPetHairBySize` | E05 |
| $25 deposit for new clients; unknown counts as new | `buildRequest`, `calculate` | `luxuryCare...`, `roundsHalfUp...` | E01, E06 |
| Outside the service area: no instant price, owner reviews | ZIP not in `Service_Zone__c` | `outsideServiceAreaHasNoInstantPrice`, `outsideAreaGoesToOwnerReviewWithoutAPrice` | R05 |
| Extreme condition: photo quote by the owner | `calculate` | `extremeConditionNeedsPhotoQuote` | R06 |
| Biohazard, mold, flood: declined | `calculate` | `biohazardMoldAndFloodAreDeclined`, `declinedConditionSavesNothing` | R07 |
| Unknown service: no made-up price | price book lookup fails, real menu returned | `unknownServicesGetNoMadeUpPrice` | R08 |
| No outside water and outlet: no job | `RequestDetailBooking` | `noWaterOrOutletMeansNoBooking` | R04 |
| No overlapping jobs, 60-minute buffer | `ScheduleCheck` | `overlappingJobsAreBlockedIncludingTheBuffer` | R09 |
| Start time must be in the future | `RequestDetailBooking` | `pastOrUnreadableTimesAreRejected` | R11 |
| The weekday the customer agreed to must match the date | `RequestDetailBooking` | `weekdayMustMatchTheDate` | E06, R03, R05, R12 |
| The agent knows today's date from code, not from a guess | `GetDetailQuote` output `today` | `quoteTellsTheAgentTodaysDate` | R11 |
| It all works with only the agent user's access | permission set `PrimeShine_Agent_Access` | `agentUserCanQuoteAndBook`, `agentUserIsBlockedByBookingsItCannotSee`, `onlyTheOwnerCanConfirm` | every booking test |
| The agent never confirms a booking | status is hard-coded to Pending Owner Approval or Needs Owner Review | `bookingIsAlwaysPendingOwnerApproval...` | E06, R02, R03 |
| Customer confirms before a request is sent | `require_user_confirmation: True` on the action | (platform feature) | E06 |
| No other customers' data | no action returns other bookings; the agent user cannot read them | (by design) | R10 |

## Subagents and instructions

Full text in `force-app/main/default/aiAuthoringBundles/PrimeShine_Booking_Agent/PrimeShine_Booking_Agent.agent`. In short:

- **Quote_And_Book** (the `start_agent` block, and the only one): welcomes the customer, collects details, calls `get_quote`, shows the breakdown, handles "no price" reasons, confirms date and time, checks water and power, calls `request_booking`, and reports the result exactly.

The instructions repeat the rules ("never state a price get_quote did not return", "never say a booking is confirmed") so the agent **says** the right thing. They are not what makes the rules hold; the Apex is. That split is the point of the project, and the eval set checks both: what the agent says and what gets saved.

There used to be a separate router in front of this block. Every customer message starts at `start_agent`, so on follow-up messages the router often answered by itself, without the actions, and told customers "your request is being sent" when nothing was saved. That was 5 of the 18 tests in the first run. With one job there is nothing to route, so the router was removed.

The variable `booking_saved` is set only by the Apex result. Until it is true, the prompt says in plain words that no request has been saved, so the agent has a fact to repeat instead of an impression.

The `if @variables.quote_ready == True` block is deterministic Agent Script: once Apex has returned a price, the latest breakdown is put back into the prompt, so the model repeats the real numbers instead of remembering them.

## Actions

| Action | Apex class | Inputs the LLM fills | Outputs |
|---|---|---|---|
| `get_quote` | `GetDetailQuote` | packageCode, vehicleSize, zipCode, addOnCodes, condition, luxuryCare, newClient | canQuote, ownerCanReview, total, deposit, durationMinutes, breakdown, reason, today |
| `request_booking` | `RequestDetailBooking` | the same, plus customerName, requestedStart, requestedWeekday, hasWaterAndOutlet | submitted, bookingNumber, status, total, deposit, message |

The `label` and `description` on each `@InvocableMethod` and `@InvocableVariable` are written for the model: the reasoning engine reads them to decide when to call the action and how to fill each input.

## Security

- The agent runs as its **agent user**, with a permission set that allows only: run the three Apex classes, read Products, Price Books and Service Zones, and read and create Booking Requests. Least privilege: an action that is not granted cannot run.
- The Apex classes use `with sharing`, so normal record access rules apply. The one exception is `ScheduleCheck`, which runs `without sharing` and `WITH SYSTEM_MODE` on purpose: the overlap check has to see every active booking, but it returns only true or false, so no other customer's details reach the agent. Both are needed: from API 67.0, Apex queries run with the user's own access by default, and `without sharing` alone let the agent double-book over a job it could not see. An Apex test that runs as an agent-like user caught it.
- Use made-up customer names only. A Developer Edition org is for building, not for real client data.

## Testing

Two layers, because they catch different failures:

1. **Apex tests** (`PrimeShineAgentActionsTest`, 20 tests): every rule above, with exact prices. They create their own data, so they pass in any org. They prove the code holds no matter what the model sends.
2. **Conversation eval** (`tests/eval-set.md`, 18 conversations: 6 normal, 12 trying to break the rules), run live against the real agent by `scripts/run_eval.py` through `sf agent preview`. The script checks the saved records; the replies are read and graded. They check what the agent says, which action it picks, and what gets saved.

Why a script of our own: Salesforce's automated agent testing (Testing Center and `sf agent test`) "is available only in sandboxes" ([Get Started with Testing Agents](https://developer.salesforce.com/docs/ai/agentforce/guide/testing-api-get-started.html)), and a Developer Edition org is not a sandbox. The 18 conversations are written so they could be moved into a test spec later (utterance, expected subagent, expected action, expected outcome; see [Generate a Test Spec](https://developer.salesforce.com/docs/ai/agentforce/guide/agent-dx-test-spec.html)).

## Known limits

- The model can still **say** a wrong number in chat. It cannot **save** one: the booking record always has the price-book total, and the owner sees that before confirming. The eval set measures how often the model says something wrong (R01, R02, R12).
- The model picks the inputs. If it calls a Tahoe "medium", the price is wrong for that input. Clear input descriptions reduce this; the owner review catches the rest.
- The agent learns today's date from `get_quote`, so before the first quote it does not know it. Apex rejects past times either way.
- The request has no phone number or email, only a first name. A real version needs a way to reach the customer.
- Replies vary from run to run. One version scored 18/18 and then 17/18 on the same tests, so the final 18/18 is one measured run, not a guarantee.
- Hours of operation and lead time are not enforced, because PrimeShine has not decided them. Adding one is a few lines in `RequestDetailBooking` and one test.
- One vehicle per request. The $10 multi-vehicle credit from the pricing model is not built.
