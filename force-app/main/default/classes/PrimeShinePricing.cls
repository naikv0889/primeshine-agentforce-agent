/**
 * PrimeShinePricing - the pricing rules for PrimeShine Detail Co.
 *
 * The AI agent never computes a price. Both agent actions (GetDetailQuote and
 * RequestDetailBooking) call this class, so the same rules apply everywhere:
 *   - package and add-on prices come from the Standard Price Book (Product2 + PricebookEntry)
 *   - travel fees come from Service_Zone__c; a ZIP that is not listed is outside the area
 *   - size factor, luxury care, heavy condition and the new-client deposit are fixed here
 *   - every line rounds half-up to whole dollars
 *   - there is no discount input anywhere, so nothing the model says can create one
 */
public with sharing class PrimeShinePricing {

    public static final Map<String, Decimal> SIZE_FACTORS = new Map<String, Decimal>{
        'small' => 1.00,
        'medium' => 1.10,
        'large' => 1.25
    };
    public static final Decimal LUXURY_RATE = 0.10;      // +10% of (base x size)
    public static final Decimal HEAVY_RATE = 0.25;       // +25% of the interior part
    public static final Decimal NEW_CLIENT_DEPOSIT = 25; // counts toward the job
    public static final Integer BUFFER_MINUTES = 60;     // drive and setup time between jobs

    public static final String FAMILY_PACKAGE = 'Package';
    public static final String FAMILY_ADD_ON = 'Add-on';

    private static final Set<String> DECLINED_CONDITIONS = new Set<String>{ 'biohazard', 'mold', 'flood' };
    private static final Set<String> PRICED_CONDITIONS = new Set<String>{ 'normal', 'heavy' };

    public class QuoteRequest {
        public String packageCode = '';
        public String vehicleSize = '';
        public String zipCode = '';
        public List<String> addOnCodes = new List<String>();
        public String condition = 'normal';
        public Boolean luxuryCare = false;
        public Boolean newClient = true;
    }

    public class QuoteResult {
        public Boolean canQuote = false;
        public Boolean ownerCanReview = false;
        public String reason = '';
        public Decimal total = 0;
        public Decimal deposit = 0;
        public Integer durationMinutes = 0;
        public String summary = '';
        public List<String> lines = new List<String>();

        /** The text shown to the customer and saved on the booking. */
        public String breakdown() {
            List<String> all = new List<String>{ summary };
            all.addAll(lines);
            if (canQuote) {
                all.add('Total: $' + total);
                if (deposit > 0) {
                    all.add('Deposit due at booking: $' + deposit + ' (counts toward the total)');
                }
            } else if (String.isNotBlank(reason)) {
                all.add('No price: ' + reason);
            }
            return String.join(all, '\n');
        }
    }

    /** Builds a request from the flat values an agent action passes in, cleaning up casing and spacing. */
    public static QuoteRequest buildRequest(String packageCode, String vehicleSize, String zipCode,
            String addOnCodes, String condition, Boolean luxuryCare, Boolean newClient) {
        QuoteRequest req = new QuoteRequest();
        req.packageCode = toCode(packageCode);
        req.vehicleSize = String.isBlank(vehicleSize) ? '' : vehicleSize.trim().toLowerCase();
        req.zipCode = String.isBlank(zipCode) ? '' : zipCode.trim();
        if (String.isNotBlank(addOnCodes)) {
            for (String part : addOnCodes.split(',')) {
                if (String.isNotBlank(part)) {
                    req.addOnCodes.add(toCode(part));
                }
            }
        }
        req.condition = String.isBlank(condition) ? 'normal' : condition.trim().toLowerCase();
        req.luxuryCare = luxuryCare == true;
        // Unknown counts as a new client, so the deposit is never skipped by accident.
        req.newClient = newClient != false;
        return req;
    }

    public static QuoteResult calculate(QuoteRequest req) {
        QuoteResult result = new QuoteResult();
        result.summary = 'Request: ' + req.packageCode + ', ' + req.vehicleSize + ' vehicle, ZIP ' + req.zipCode
            + ', condition ' + req.condition
            + (req.addOnCodes.isEmpty() ? '' : ', add-ons ' + String.join(req.addOnCodes, ' '))
            + (req.luxuryCare ? ', luxury care' : '');

        // 1. Rules that need no database.
        if (!SIZE_FACTORS.containsKey(req.vehicleSize)) {
            result.reason = 'Vehicle size must be small, medium, or large.';
            return result;
        }
        if (DECLINED_CONDITIONS.contains(req.condition)) {
            result.reason = 'PrimeShine does not take vehicles with biohazards (bodily fluids), heavy mold, or flood damage.';
            return result;
        }
        if (!PRICED_CONDITIONS.contains(req.condition) && req.condition != 'extreme') {
            result.reason = 'Condition must be normal, heavy, or extreme.';
            return result;
        }

        // 2. Service area. Outside the area there is no instant price; the owner decides.
        List<Service_Zone__c> zones = [
            SELECT Zone__c, Travel_Fee__c
            FROM Service_Zone__c
            WHERE Name = :req.zipCode
            LIMIT 1
        ];
        if (zones.isEmpty()) {
            result.reason = 'ZIP ' + req.zipCode + ' is outside the PrimeShine service area, so there is no instant price. The owner can review the request.';
            result.ownerCanReview = true;
            return result;
        }
        if (req.condition == 'extreme') {
            result.reason = 'A vehicle in extreme condition needs a photo quote: the owner sets the price after seeing 3-6 photos (front seats, back seats, carpets).';
            result.ownerCanReview = true;
            return result;
        }

        // 3. Prices from the Standard Price Book.
        List<String> addOns = new List<String>();
        for (String code : req.addOnCodes) {
            // Pet hair is priced by size: PET_HAIR becomes PET_HAIR_SMALL, PET_HAIR_MEDIUM or PET_HAIR_LARGE.
            addOns.add(code == 'PET_HAIR' ? 'PET_HAIR_' + req.vehicleSize.toUpperCase() : code);
        }
        Set<String> codes = new Set<String>(addOns);
        codes.add(req.packageCode);

        Map<String, PricebookEntry> entries = new Map<String, PricebookEntry>();
        for (PricebookEntry entry : [
            SELECT UnitPrice, Product2.Name, Product2.ProductCode, Product2.Family,
                   Product2.Duration_Minutes__c, Product2.Interior_Portion__c, Product2.Interior_Minutes__c
            FROM PricebookEntry
            WHERE Pricebook2Id = :standardPricebookId()
              AND IsActive = true
              AND Product2.IsActive = true
              AND Product2.ProductCode IN :codes
        ]) {
            entries.put(entry.Product2.ProductCode.toUpperCase(), entry);
        }

        PricebookEntry pkg = entries.get(req.packageCode);
        if (pkg == null || pkg.Product2.Family != FAMILY_PACKAGE) {
            result.reason = 'Unknown package "' + req.packageCode + '". Packages: '
                + String.join(activeCodes(FAMILY_PACKAGE), ', ') + '.';
            return result;
        }
        for (String code : addOns) {
            PricebookEntry addOn = entries.get(code);
            if (addOn == null || addOn.Product2.Family != FAMILY_ADD_ON) {
                result.reason = 'Unknown add-on "' + code + '". Add-ons: '
                    + String.join(activeCodes(FAMILY_ADD_ON), ', ') + '.';
                return result;
            }
        }

        // 4. The math. Each line rounds half-up to whole dollars.
        Decimal factor = SIZE_FACTORS.get(req.vehicleSize);
        Decimal sized = pkg.UnitPrice * factor;
        Decimal total = 0;

        Decimal packageLine = money(sized);
        result.lines.add(pkg.Product2.Name + ' (' + req.vehicleSize + '): $' + packageLine);
        total += packageLine;

        if (req.luxuryCare) {
            Decimal luxury = money(sized * LUXURY_RATE);
            result.lines.add('Luxury care (+10%): $' + luxury);
            total += luxury;
        }

        Decimal interiorPortion = valueOrZero(pkg.Product2.Interior_Portion__c);
        if (req.condition == 'heavy' && interiorPortion > 0) {
            Decimal heavy = money(interiorPortion * factor * HEAVY_RATE);
            result.lines.add('Heavy condition (+25% of the interior part): $' + heavy);
            total += heavy;
        }

        for (String code : addOns) {
            PricebookEntry addOn = entries.get(code);
            Decimal addOnLine = money(addOn.UnitPrice);
            result.lines.add(addOn.Product2.Name + ': $' + addOnLine);
            total += addOnLine;
        }

        Decimal travel = money(valueOrZero(zones[0].Travel_Fee__c));
        if (travel > 0) {
            result.lines.add('Travel, zone ' + zones[0].Zone__c + ': $' + travel);
            total += travel;
        }

        Decimal minutes = valueOrZero(pkg.Product2.Duration_Minutes__c) * factor;
        if (req.condition == 'heavy') {
            minutes += valueOrZero(pkg.Product2.Interior_Minutes__c) * factor * HEAVY_RATE;
        }

        result.canQuote = true;
        result.total = total;
        result.deposit = req.newClient ? NEW_CLIENT_DEPOSIT : 0;
        result.durationMinutes = minutes.setScale(0, RoundingMode.HALF_UP).intValue();
        return result;
    }

    /** "complete interior" or "Complete-Interior" becomes COMPLETE_INTERIOR. */
    public static String toCode(String value) {
        if (String.isBlank(value)) {
            return '';
        }
        return value.trim().toUpperCase().replaceAll('[^A-Z0-9]+', '_').removeStart('_').removeEnd('_');
    }

    private static Decimal money(Decimal amount) {
        return amount.setScale(0, RoundingMode.HALF_UP);
    }

    private static Decimal valueOrZero(Decimal value) {
        return value == null ? 0 : value;
    }

    /** Codes the customer can ask for, read from the price book so the list is never stale. */
    private static List<String> activeCodes(String family) {
        List<String> found = new List<String>();
        for (Product2 product : [
            SELECT ProductCode
            FROM Product2
            WHERE IsActive = true AND Family = :family AND ProductCode != null
            ORDER BY ProductCode
        ]) {
            String code = product.ProductCode.toUpperCase();
            if (code.startsWith('PET_HAIR_')) {
                code = 'PET_HAIR';
            }
            if (!found.contains(code)) {
                found.add(code);
            }
        }
        return found;
    }

    // Tests cannot query the standard price book, so they have to ask for its Id.
    private static Id standardPricebookId() {
        if (Test.isRunningTest()) {
            return Test.getStandardPricebookId();
        }
        return [SELECT Id FROM Pricebook2 WHERE IsStandard = true LIMIT 1].Id;
    }
}
