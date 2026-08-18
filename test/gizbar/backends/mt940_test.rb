require "test_helper"
require "gizbar/backends/mt940"

class Mt940Test < Minitest::Test
  def statement
    @statement ||= Gizbar.parse(fixture("mbank_retail/statement.sta")).first
  end

  def test_reads_the_account_from_the_identification_field
    assert_equal "PL2210000001000000000000000001", statement.account_number
    assert_equal "PL2210000001000000000000000001", statement.account_iban
    assert Gizbar::Normalize.valid_iban?(statement.account_iban)
  end

  # mBank's retail export puts the period's start date in the statement number
  # field, so it identifies nothing. That is why deduplication does not lean on
  # it.
  def test_reads_the_statement_number_even_when_it_is_a_date
    assert_equal "260701", statement.number
    assert_nil statement.sequence
  end

  def test_splits_a_statement_number_from_its_sequence
    other = Gizbar.parse(fixture("generic/statement.sta")).first

    assert_equal "5", other.number
    assert_equal "1", other.sequence
  end

  def test_reads_the_balances_and_the_period
    assert_equal money(0), statement.opening_balance.money
    assert_equal money("6728.41"), statement.closing_balance.money
    assert_equal "PLN", statement.currency
    assert_equal Date.new(2026, 7, 1), statement.period_start
    assert_equal Date.new(2026, 7, 31), statement.period_end
    assert_nil statement.available_balance
  end

  def test_amounts_are_bigdecimal_not_float
    assert_kind_of Gizbar::Money, statement.transactions.first.money
    assert_kind_of BigDecimal, statement.transactions.first.amount
    assert_kind_of BigDecimal, statement.opening_balance.amount
  end

  def test_reads_both_dates_from_the_entry_line
    entry = statement.transactions.first

    assert_equal Date.new(2026, 7, 1), entry.date
    assert_equal Date.new(2026, 7, 1), entry.entry_date
  end

  # :61: has no currency of its own; it belongs to the statement. CAMT.053 does
  # carry one per entry, so the contract always shows one and the backend copies
  # it down.
  def test_copies_the_currency_onto_every_entry
    assert_equal ["PLN"], statement.transactions.map(&:currency).uniq
  end

  def test_reads_the_entry_reference
    assert_equal "00000000101", statement.transactions.first.customer_reference
  end

  # MT940 fills the account holder's reference with a literal placeholder when
  # there is none, which is not a reference and should not be stored as one.
  def test_treats_nonref_as_no_reference
    entry = Gizbar.parse(fixture("generic/statement.sta")).first.transactions.first

    assert_nil entry.customer_reference
    assert_equal "8327000000000001", entry.bank_reference
  end

  # MT940 marks a reversal RC or RD, and the letter after the R is the entry
  # being undone, not the direction of this one. Undoing a credit takes the
  # money back out; undoing a debit puts it back in. Reading the C in RC books
  # a refund as an incoming payment - money that has gone back to the customer,
  # offered to settle an invoice.
  def test_a_reversal_moves_money_the_opposite_way_to_the_letter_in_its_mark
    entries = Gizbar.parse(fixture("generic/reversals.sta")).first.transactions

    assert_equal %i[credit debit debit credit], entries.map(&:credit_debit)
    assert_equal [false, true, false, true], entries.map(&:reversal?)
  end

  # The arithmetic is what makes the previous test more than an assertion about
  # our own opinion: these balances are the bank's, and they only add up when
  # the reversals are read this way. Getting it backwards leaves the statement
  # out by twice the two reversed amounts.
  def test_a_statement_with_reversals_balances
    statement = Gizbar.parse(fixture("generic/reversals.sta")).first

    assert_predicate statement, :balanced?
    assert_equal money("230.00", "EUR"), statement.net_total
  end

  def test_carries_provenance_on_every_entry
    entry = statement.transactions.first

    assert_equal :mt940, entry.source_format
    assert_equal :mbank_retail, entry.source_dialect
    assert_equal Gizbar::VERSION, entry.gizbar_version
    assert_includes entry.raw, ":61:2607010701C1230,00S16000000000101"
    assert_includes entry.raw, ":86:160~00B160"
  end

  def test_reads_every_statement_in_a_file
    statements = Gizbar.parse(fixture("mbank_retail/two_statements.sta"))

    assert_equal 2, statements.size
    assert_equal %w[260701 260702], statements.map(&:number)
    assert_equal([2, 2], statements.map { |s| s.transactions.size })
    assert(statements.all?(&:balanced?))
  end

  def test_transcodes_when_told_the_encoding
    utf8 = fixture("mbank_retail/statement.sta")
    parsed = Gizbar.parse(utf8.encode("Windows-1250"), encoding: "Windows-1250").first

    assert_equal "DANE TESTOWE SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ",
                 parsed.transactions.first.counterparty_name
  end

  # Character set detectors get Polish diacritics wrong on short inputs, and the
  # failure is silent: the file parses and the names are mangled. Refusing beats
  # guessing.
  def test_refuses_to_guess_an_encoding
    latin2 = fixture("mbank_retail/statement.sta").encode("Windows-1250")

    error = assert_raises(Gizbar::MalformedInputError) { Gizbar.parse(latin2) }

    assert_match(/not valid UTF-8/, error.message)
  end

  def test_raises_when_the_statement_does_not_balance
    error = assert_raises(Gizbar::UnbalancedStatementError) do
      Gizbar.parse(fixture("mbank_retail/unbalanced.sta"))
    end

    assert_equal money("100.00"), error.statement.balance_delta
    assert_equal 11, error.statement.transactions.size
  end

  def test_raises_when_a_statement_has_no_closing_balance
    truncated = fixture("mbank_retail/statement.sta").sub(/^:62F:.*\z/m, "")

    error = assert_raises(Gizbar::MalformedInputError) { Gizbar.parse(truncated) }

    assert_match(/:62F:/, error.message)
  end

  # The guard exists for a parsing library that starts skipping lines it cannot
  # read. Counting the :61: lines in the input is independent of whatever the
  # library was configured to do, so an entry cannot go missing quietly.
  def test_raises_when_fewer_entries_come_back_than_the_input_lists
    source = fixture("mbank_retail/statement.sta")
    doctored = Cmxl.parse(source.dup, encoding: "UTF-8")
    doctored.first.fields.delete(doctored.first.transactions.last)

    error = Cmxl.stub(:parse, doctored) do
      assert_raises(Gizbar::MalformedInputError) { Gizbar.parse(source) }
    end

    assert_match(/11 :61: lines but 10 were read/, error.message)
  end

  def test_detects_the_format
    assert_equal :mt940, statement.source_format
  end

  def test_raises_on_input_that_is_no_format_it_knows
    error = assert_raises(Gizbar::UnknownFormatError) { Gizbar.parse("<Document/>") }

    assert_match(/Could not tell what format/, error.message)
  end

  def test_a_named_format_skips_detection
    assert_equal 11, Gizbar.parse(fixture("mbank_retail/statement.sta"), format: :mt940)
                           .first.transactions.size
  end

  def test_raises_on_an_unknown_named_format
    assert_raises(Gizbar::UnknownFormatError) { Gizbar.parse("anything", format: :camt053) }
  end

  def test_raises_on_an_unknown_named_dialect
    assert_raises(Gizbar::UnknownDialectError) do
      Gizbar.parse(fixture("mbank_retail/statement.sta"), dialect: :pko_bp)
    end
  end
end
