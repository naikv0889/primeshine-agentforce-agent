/**
 * Agent action: Request Detail Booking.
 *
 * Saves a booking request for the owner. The rules live here, not in the prompt:
 *   - no outside water and no electrical outlet: no booking (PrimeShine cannot do the job)
 *   - the start time must be readable and in the future
 *   - the weekday the customer agreed to must match the date (models get weekdays wrong)
 *   - the price is recomputed from the price book; there is no price input
 *   - a new job may not overlap another one, including the 60-minute buffer
 *   - the status is always Pending Owner Approval (or Needs Owner Review);
 *     this class has no way to set Confirmed, so the agent can never confirm a booking
 */
public with sharing class RequestDetailBooking {

    public static final String STATUS_PENDING = 'Pending Owner Approval';
    public static final String STATUS_OWNER_REVIEW = 'Needs Owner Review';
    // PrimeShine works in Eastern Time. Times are read in this zone no matter
    // which user the agent runs as, so a wrong user setting cannot shift a booking.
    public static final String BUSINESS_TIME_ZONE = 'America/New_York';

    public class BookingInput {
        @InvocableVariable(required=true label='Customer Name' description='First name the customer gave')
        public String customerName;

        @InvocableVariable(required=true label='Requested Start' description='Start time the customer confirmed, as YYYY-MM-DD HH:MM in 24-hour Eastern Time, for example 2027-01-09 10:00')
        public String requestedStart;

        @InvocableVariable(required=true label='Requested Weekday' description='Day of the week the customer agreed to for that date, for example Saturday')
        public String requestedWeekday;

        @InvocableVariable(required=true label='Has Water And Outlet' description='True only if the customer said there is an outside water spigot AND an electrical outlet the team can use')
        public Boolean hasWaterAndOutlet;

        @InvocableVariable(required=true label='Package Code' description='One of EXPRESS_EXTERIOR, EXPRESS_INTERIOR, COMPLETE_EXTERIOR, COMPLETE_INTERIOR, COMPLETE_VEHICLE')
        public String packageCode;

        @InvocableVariable(required=true label='Vehicle Size' description='small, medium, or large')
        public String vehicleSize;

        @InvocableVariable(required=true label='ZIP Code' description='Five-digit ZIP code where the vehicle will be detailed')
        public String zipCode;

        @InvocableVariable(label='Add-on Codes' description='Optional, comma-separated: ENGINE_BAY, HEADLIGHTS, ODOR_OZONE, PET_HAIR')
        public String addOnCodes;

        @InvocableVariable(label='Condition' description='normal, heavy, extreme, biohazard, mold, or flood. Default normal.')
        public String condition;

        @InvocableVariable(label='Luxury Care' description='True for luxury or exotic makes, or delicate paint or leather')
        public Boolean luxuryCare;

        @InvocableVariable(label='New Client' description='True if the customer has never booked PrimeShine before')
        public Boolean newClient;
    }

    public class BookingOutput {
        @InvocableVariable(label='Submitted' description='True if a request was saved for the owner')
        public Boolean submitted;

        @InvocableVariable(label='Booking Number' description='Request number, for example BR-0007')
        public String bookingNumber;

        @InvocableVariable(label='Status' description='Pending Owner Approval or Needs Owner Review. Never Confirmed.')
        public String status;

        @InvocableVariable(label='Total' description='Price saved on the request, from the price book')
        public Decimal total;

        @InvocableVariable(label='Deposit' description='Deposit due at booking, if any')
        public Decimal deposit;

        @InvocableVariable(label='Message' description='What happened, to tell the customer')
        public String message;
    }

    @InvocableMethod(label='Request Detail Booking' description='Sends a PrimeShine booking request to the owner. It recomputes the price from the price book and saves the request as Pending Owner Approval, or Needs Owner Review when there is no instant price. It cannot confirm a booking.')
    public static List<BookingOutput> requestBooking(List<BookingInput> inputs) {
        List<BookingOutput> outputs = new List<BookingOutput>();
        for (BookingInput input : inputs) {
            outputs.add(requestOne(input));
        }
        return outputs;
    }

    private static BookingOutput requestOne(BookingInput input) {
        BookingOutput output = new BookingOutput();
        output.submitted = false;

        // Rule: no water or no outlet means PrimeShine cannot do the job.
        if (input.hasWaterAndOutlet != true) {
            output.message = 'PrimeShine needs an outside water spigot and an electrical outlet at the vehicle. '
                + 'Without both the job cannot be done, so no booking was sent. The customer can contact the owner to talk it through.';
            return output;
        }

        Datetime startAt = parseStart(input.requestedStart);
        if (startAt == null) {
            output.message = 'The start time could not be read. Use YYYY-MM-DD HH:MM in 24-hour Eastern Time, for example 2027-01-09 10:00.';
            return output;
        }
        if (startAt <= Datetime.now()) {
            output.message = describe(startAt) + ' has already passed. Ask the customer for a future date and time.';
            return output;
        }
        // Rule: a wrong weekday means the customer may be picturing a different date.
        String weekday = startAt.format('EEEE', BUSINESS_TIME_ZONE);
        if (input.requestedWeekday == null || !weekday.equalsIgnoreCase(input.requestedWeekday.trim())) {
            output.message = 'Nothing was sent: the weekday and the date do not match. That date is ' + describe(startAt)
                + '. Ask the customer which day they want.';
            return output;
        }

        // The price is recomputed here. Whatever the conversation said, this is the number saved.
        PrimeShinePricing.QuoteResult priced;
        try {
            priced = PrimeShinePricing.calculate(PrimeShinePricing.buildRequest(
                input.packageCode, input.vehicleSize, input.zipCode, input.addOnCodes,
                input.condition, input.luxuryCare, input.newClient));
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'RequestDetailBooking pricing failed: ' + e.getMessage());
            output.message = 'The request could not be priced right now, so nothing was sent. The owner can follow up.';
            return output;
        }

        Booking_Request__c booking = new Booking_Request__c(
            Customer_Name__c = input.customerName == null ? null : input.customerName.left(80),
            ZIP_Code__c = input.zipCode == null ? null : input.zipCode.trim().left(10),
            Requested_Start__c = startAt,
            Quote_Breakdown__c = priced.breakdown().left(2000)
        );

        if (priced.canQuote) {
            Datetime endAt = startAt.addMinutes(priced.durationMinutes);
            if (new ScheduleCheck().hasConflict(startAt, endAt)) {
                output.message = 'That time overlaps another job (PrimeShine keeps ' + PrimeShinePricing.BUFFER_MINUTES
                    + ' minutes between jobs). Ask the customer for a different time.';
                return output;
            }
            booking.Requested_End__c = endAt;
            booking.Quoted_Total__c = priced.total;
            booking.Deposit__c = priced.deposit;
            booking.Status__c = STATUS_PENDING;
        } else if (priced.ownerCanReview) {
            booking.Status__c = STATUS_OWNER_REVIEW;
            booking.Owner_Review_Reason__c = priced.reason.left(255);
        } else {
            output.message = priced.reason;
            return output;
        }

        try {
            insert booking;
        } catch (DmlException e) {
            output.message = 'The request could not be saved: ' + e.getDmlMessage(0);
            return output;
        }

        booking = [SELECT Name, Status__c FROM Booking_Request__c WHERE Id = :booking.Id];
        output.submitted = true;
        output.bookingNumber = booking.Name;
        output.status = booking.Status__c;
        output.total = priced.canQuote ? priced.total : null;
        output.deposit = priced.canQuote ? priced.deposit : null;
        output.message = booking.Status__c == STATUS_PENDING
            ? 'Booking request ' + booking.Name + ' for ' + describe(startAt) + ' was sent. It is not confirmed until the owner approves it.'
            : 'Request ' + booking.Name + ' for ' + describe(startAt) + ' was sent to the owner for review. There is no price yet; the owner will follow up.';
        return output;
    }

    /** "Saturday, January 9, 2027 at 10:00 AM", in Eastern Time. */
    private static String describe(Datetime value) {
        return value.format('EEEE, MMMM d, yyyy \'at\' h:mm a', BUSINESS_TIME_ZONE);
    }

    /** Reads "2027-01-09 10:00" (or with seconds) as Eastern Time. Returns null if unreadable. */
    public static Datetime parseStart(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            String text = value.trim().replace('T', ' ');
            if (text.length() == 16) {
                text += ':00';
            }
            // Read the digits as if they were GMT, then shift by Eastern's offset at that moment.
            Datetime asGmt = Datetime.valueOfGmt(text);
            Integer offsetMs = TimeZone.getTimeZone(BUSINESS_TIME_ZONE).getOffset(asGmt);
            return asGmt.addSeconds(-offsetMs / 1000);
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * Sees every booking on purpose: the agent user cannot read other customers'
     * bookings, but the schedule check has to count them. "without sharing" alone is
     * not enough: from API 67.0 queries run with the user's own access unless they say
     * WITH SYSTEM_MODE. It returns only true or false, so no booking details reach the agent.
     */
    private without sharing class ScheduleCheck {
        public Boolean hasConflict(Datetime startAt, Datetime endAt) {
            Datetime windowStart = startAt.addMinutes(-PrimeShinePricing.BUFFER_MINUTES);
            Datetime windowEnd = endAt.addMinutes(PrimeShinePricing.BUFFER_MINUTES);
            Integer overlapping = [
                SELECT COUNT()
                FROM Booking_Request__c
                WHERE Status__c IN ('Pending Owner Approval', 'Confirmed')
                  AND Requested_Start__c < :windowEnd
                  AND Requested_End__c > :windowStart
                WITH SYSTEM_MODE
            ];
            return overlapping > 0;
        }
    }
}