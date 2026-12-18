/**
 * Agent action: Get Detail Quote.
 *
 * The agent fills in what the customer said (package, size, ZIP, ...) and this
 * class returns the price. There is no price or discount input, so the model
 * has no way to pass one in. The labels and descriptions below are what the
 * Agentforce reasoning engine reads when it decides to call this action and
 * how to fill each input, so they are written for the model.
 */
public with sharing class GetDetailQuote {

    public class QuoteInput {
        @InvocableVariable(required=true label='Package Code' description='One of EXPRESS_EXTERIOR, EXPRESS_INTERIOR, COMPLETE_EXTERIOR, COMPLETE_INTERIOR, COMPLETE_VEHICLE')
        public String packageCode;

        @InvocableVariable(required=true label='Vehicle Size' description='small (coupe, sedan, hatchback), medium (small SUV, crossover, midsize truck), or large (3-row SUV, full-size truck, minivan, van)')
        public String vehicleSize;

        @InvocableVariable(required=true label='ZIP Code' description='Five-digit ZIP code where the vehicle will be detailed')
        public String zipCode;

        @InvocableVariable(label='Add-on Codes' description='Optional, comma-separated: ENGINE_BAY, HEADLIGHTS, ODOR_OZONE, PET_HAIR. Leave blank for none.')
        public String addOnCodes;

        @InvocableVariable(label='Condition' description='normal; heavy (heavy dirt, sand, stains, light pet hair); extreme (years of buildup, smoke smell); biohazard (bodily fluids); mold; or flood. Default normal.')
        public String condition;

        @InvocableVariable(label='Luxury Care' description='True for luxury or exotic makes, or delicate paint or leather')
        public Boolean luxuryCare;

        @InvocableVariable(label='New Client' description='True if the customer has never booked PrimeShine before')
        public Boolean newClient;
    }

    public class QuoteOutput {
        @InvocableVariable(label='Can Quote' description='True only when a price was computed from the price book')
        public Boolean canQuote;

        @InvocableVariable(label='Owner Can Review' description='True when there is no instant price but the owner can review the request (outside the service area, or extreme condition)')
        public Boolean ownerCanReview;

        @InvocableVariable(label='Total' description='Total price in US dollars, from the price book')
        public Decimal total;

        @InvocableVariable(label='Deposit' description='Deposit due at booking in US dollars; it counts toward the total')
        public Decimal deposit;

        @InvocableVariable(label='Duration Minutes' description='Estimated length of the job in minutes')
        public Integer durationMinutes;

        @InvocableVariable(label='Breakdown' description='Each price line, to show the customer as written')
        public String breakdown;

        @InvocableVariable(label='Reason' description='Why there is no price, when Can Quote is false')
        public String reason;

        @InvocableVariable(label='Today' description='Today in Eastern Time, with the correct weekday. Use it to judge every date.')
        public String today;
    }

    @InvocableMethod(label='Get Detail Quote' description='Computes the price of a PrimeShine mobile detail from the price book: package, vehicle size, luxury care, condition, add-ons and travel. This is the only source of prices. There are no discounts.')
    public static List<QuoteOutput> getQuote(List<QuoteInput> inputs) {
        // Agentforce sends one input per call. Each call runs 2-3 queries, which is
        // fine at that size; a bulk caller would need the queries moved out of the loop.
        List<QuoteOutput> outputs = new List<QuoteOutput>();
        for (QuoteInput input : inputs) {
            outputs.add(quoteOne(input));
        }
        return outputs;
    }

    private static QuoteOutput quoteOne(QuoteInput input) {
        QuoteOutput output = new QuoteOutput();
        // Models guess dates and weekdays badly, so the code tells the agent what day it is.
        output.today = Datetime.now().format('EEEE, MMMM d, yyyy', RequestDetailBooking.BUSINESS_TIME_ZONE);
        try {
            PrimeShinePricing.QuoteResult priced = PrimeShinePricing.calculate(PrimeShinePricing.buildRequest(
                input.packageCode, input.vehicleSize, input.zipCode, input.addOnCodes,
                input.condition, input.luxuryCare, input.newClient));
            output.canQuote = priced.canQuote;
            output.ownerCanReview = priced.ownerCanReview;
            output.total = priced.canQuote ? priced.total : null;
            output.deposit = priced.canQuote ? priced.deposit : null;
            output.durationMinutes = priced.canQuote ? priced.durationMinutes : null;
            output.breakdown = priced.breakdown();
            output.reason = priced.reason;
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'GetDetailQuote failed: ' + e.getMessage());
            output.canQuote = false;
            output.ownerCanReview = true;
            output.reason = 'The price could not be computed right now. The owner can review the request.';
        }
        return output;
    }
}