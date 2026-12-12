# A chain's anniversaries are anchored to its original Nisab crossing. A
# correction changes one boundary and the start of the following year.
class ZakatAssessment::HawlCycle < Data.define(:chain_start, :number, :start, :calculated_due, :corrected_due, :legacy_start)
  class << self
    def for_chain(assessment, chain_start, through:, depleted_on:)
      cycles = []
      start = chain_start
      (1..10).each do |number|
        cycle = build(assessment, chain_start, number, start: start)
        break if cycle.due.nil? || cycle.due <= start
        break if depleted_on && cycle.due >= depleted_on

        cycles << cycle
        break if cycle.due > through

        start = cycle.due
      end
      cycles
    end

    def build(assessment, chain_start, number, start:)
      legacy_start = number == 1 ? chain_start : assessment.hijri_anniversary(chain_start, number - 1)
      calculated_due = assessment.hijri_anniversary(chain_start, number)
      corrected_due = assessment.corrected_hawl_due_date(key(chain_start, number), legacy_start: legacy_start)
      new(chain_start: chain_start, number: number, start: start, calculated_due: calculated_due,
          corrected_due: corrected_due, legacy_start: legacy_start)
    end

    def key(chain_start, number) = "#{chain_start.iso8601}/#{number}"
  end

  def key = self.class.key(chain_start, number)
  def due = corrected_due || calculated_due

  # The report ordinarily shows the latest completed anniversary. When a
  # correction delays this anniversary, show it as in progress from its
  # original date, so it can still be reviewed and edited on that date.
  def shown_from = [ start, [ calculated_due, due ].min ].max
end
