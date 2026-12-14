# The Nisab threshold in the calculation currency (rule R01, sources S03, S05).
#
# 1. An official publication that is used as the Nisab (role :nisab) and
#    whose context covers the date: its published JOD amount, authority and
#    link. A publication date is not a validity period, so each entry lists
#    only the dates its own context covers.
# 2. Otherwise an estimate: 85 g of 24-karat gold at a dated JOD gold price.
#    The price is the Palestine Monetary Authority's published gold quote
#    (XAU, one troy ounce of fine gold) for the date, converted to grams.
#
# A publication with role :reference is shown beside the estimate for the
# dates it covers, never used as the Nisab: the 1447 announcement is one, so
# the Nisab follows the gold price on every day, Ramadan included.
#
# The user cannot set their own threshold or gold price. A synthetic or
# estimated value is never shown as published.
class ZakatAssessment::Nisab
  GOLD_CURRENCY = "JOD".freeze
  GOLD_GRAMS = 85
  GRAMS_PER_TROY_OUNCE = BigDecimal("31.1034768")

  Publication = Data.define(:key, :amount, :currency, :published_on, :decided_on, :applies_from, :applies_until, :url, :decision_url, :role) do
    def initialize(role: :nisab, **attributes) = super
    def applies_on?(date) = date.between?(applies_from, applies_until)
    def reference? = role == :reference
  end

  # S03: the Higher Fatwa Council's decision of 12 Feb 2026, published by Dar
  # al-Ifta on 23 Feb 2026 with Zakat al-Fitr and fidya for Ramadan 1447. It
  # adopted 7,000 JOD and allows adjustment as gold prices change. Using it
  # only in Ramadan made the Nisab flat for those weeks and jump either side,
  # so it is a reference for its own season (to 30 Ramadan 1447 = 19 Mar
  # 2026) and the Nisab is estimated from gold on every date.
  PUBLICATIONS = [
    Publication.new(
      key: "dar_al_ifta_1447",
      amount: BigDecimal("7000"),
      currency: "JOD",
      published_on: Date.new(2026, 2, 23),
      decided_on: Date.new(2026, 2, 12),
      applies_from: Date.new(2026, 2, 23),
      applies_until: Date.new(2026, 3, 19),
      url: "https://www.darifta.ps/news/shownew.php?title=%EF%BB%BF%D9%85%D9%82%D8%A7%D8%AF%D9%8A%D8%B1+%D8%B5%D8%AF%D9%82%D8%A9+%D8%A7%D9%84%D9%81%D8%B7%D8%B1%D8%8C+%D9%88%D9%81%D8%AF%D9%8A%D8%A9+%D8%A7%D9%84%D8%B5%D9%88%D9%85%D8%8C+%D9%88%D9%86%D8%B5%D8%A7%D8%A8+%D8%B2%D9%83%D8%A7%D8%A9+%D8%A7%D9%84%D9%85%D8%A7%D9%84+%D9%84%D9%87%D8%B0%D8%A7+%D8%A7%D9%84%D8%B9%D8%A7%D9%85+1447%D9%87%D9%80/2026%D9%85",
      decision_url: "https://www.darifta.ps/majles/show.php?id=481#page=1",
      role: :reference
    )
  ].freeze

  # status :ready, :pending (gold price on its way) or :missing.
  # kind :published or :gold_estimate.
  # reference: an official figure shown beside the estimate for this date,
  # not used as the Nisab.
  Result = Data.define(:status, :kind, :amount, :publication, :gold_quote, :gold_price_per_gram, :on, :reference, :conversion_quote) do
    def initialize(reference: nil, conversion_quote: nil, **attributes) = super
    def ready? = status == :ready
    def published? = kind == :published
    def estimated? = ready? && (!published? || conversion_quote&.estimated?)
    def quotes = [ gold_quote, conversion_quote ].compact
  end

  GoldPrice = Data.define(:quote, :conversion_quote) do
    def per_gram
      price = ZakatAssessment::Nisab.gold_price_per_gram(quote)
      conversion_quote.convert(price)
    end

    def quotes = [ quote, conversion_quote ]
  end

  class << self
    def publications
      PUBLICATIONS
    end

    # The official figure used as the Nisab on `date`, if any.
    def publication_for(date)
      publications.find { |publication| !publication.reference? && publication.applies_on?(date) }
    end

    # An official figure shown for reference on `date` only.
    def reference_for(date)
      publications.find { |publication| publication.reference? && publication.applies_on?(date) }
    end

    def from_gold_price_per_gram(price)
      price * GOLD_GRAMS
    end

    def gold_price_per_gram(quote)
      quote.rate / GRAMS_PER_TROY_OUNCE if quote&.usable?
    end
  end

  def initialize(assessment, rates:)
    @assessment = assessment
    @rates = rates
  end

  def resolve(on: assessment.as_of_date, &lookup)
    if (publication = self.class.publication_for(on))
      conversion = observed_quote(publication.currency, assessment.calculation_currency, on, &lookup)
      amount = conversion.convert(publication.amount)
      status = amount ? :ready : (conversion.pending? ? :pending : :missing)
      return result(status, :published, amount, on, publication: publication, conversion_quote: conversion)
    end

    gold = gold_price(on, &lookup)
    per_gram = gold.per_gram
    status = per_gram ? :ready : (gold.quotes.any?(&:pending?) ? :pending : :missing)
    result(status, :gold_estimate, (self.class.from_gold_price_per_gram(per_gram) if per_gram), on,
           gold_quote: gold.quote, gold_price_per_gram: per_gram, conversion_quote: gold.conversion_quote)
  end

  def gold_price(on, &lookup)
    gold = observed_quote(ZakatAssessment::Rates::GOLD, GOLD_CURRENCY, on, &lookup)
    conversion = observed_quote(GOLD_CURRENCY, assessment.calculation_currency, on, &lookup)
    GoldPrice.new(quote: gold, conversion_quote: conversion)
  end

  private
    attr_reader :assessment, :rates

    def observed_quote(base, target, on)
      return yield(base, target, on) if block_given?

      rates.quote(base, on: on, target: target, manual: false)
    end

    def result(status, kind, amount, on, publication: nil, gold_quote: nil, gold_price_per_gram: nil, conversion_quote: nil)
      Result.new(status: status, kind: kind, amount: amount, publication: publication, gold_quote: gold_quote,
                 gold_price_per_gram: gold_price_per_gram, on: on, reference: self.class.reference_for(on),
                 conversion_quote: conversion_quote)
    end
end
