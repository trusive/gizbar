require "test_helper"

# One pass over a whole statement, asserting the totals rather than the fields.
#
# The per-field tests each check one thing in isolation and would all keep
# passing if a change made the dialect drop a subfield across every entry at
# once. Aggregates would not: a dropped entry moves the totals, a misread sign
# moves them by twice as much, and a description the dialect stopped
# understanding moves the unparsed ratio off zero.
#
# The fixture is built to hold one of everything a real statement contains — an
# entry with no counterparty, one with no account, a name too long for its slot,
# structured remittance with and without a tax amount, split payment in both
# directions, and free text with no structure at all.
class GoldenFileTest < Minitest::Test
  def setup
    @statements = Gizbar.parse(fixture("mbank_retail/statement.sta"))
    @statement = @statements.first
  end

  def test_reads_one_statement_of_eleven_entries
    assert_equal 1, @statements.size
    assert_equal 11, @statement.transactions.size
  end

  def test_the_statement_adds_up
    assert_equal money("9681.78"), @statement.credit_total
    assert_equal money("2953.37"), @statement.debit_total
    assert_equal money("6728.41"), @statement.net_total
    assert_predicate @statement, :balanced?
  end

  def test_every_description_was_understood
    assert_equal 0, @statement.unparsed_count
    assert_in_delta 0.0, @statement.unparsed_ratio
  end

  def test_every_entry_classified
    assert_equal(
      { transfer: 4, transfer_internal: 2, transfer_vat: 2, transfer_own: 1,
        transfer_fx: 1, fee: 1 },
      @statement.transactions.group_by(&:operation).transform_values(&:size)
    )
  end

  def test_codes_map_to_the_same_operations_the_bank_documents
    assert_equal(
      { "150" => :transfer, "160" => :transfer_internal, "222" => :transfer_fx,
        "27A" => :fee, "295" => :transfer_own, "323" => :transfer,
        "D23" => :transfer_internal, "D50" => :transfer, "D95" => :transfer_vat },
      @statement.transactions.to_h { |t| [t.operation_code, t.operation] }
    )
  end

  def test_every_entry_deduplicates_distinctly
    keys = @statement.transactions.map(&:idempotency_key)

    assert_equal 11, keys.uniq.size
    assert_equal [:reference], @statement.transactions.map(&:idempotency_strategy).uniq
  end

  def test_reparsing_the_same_file_gives_the_same_keys
    again = Gizbar.parse(fixture("mbank_retail/statement.sta")).first

    assert_equal @statement.transactions.map(&:idempotency_key),
                 again.transactions.map(&:idempotency_key)
  end

  # An overlapping download re-sends entries already imported. They have to
  # deduplicate against what is stored even though they arrive inside a
  # statement covering a different period with different balances.
  def test_an_overlapping_file_repeats_the_keys_of_the_entries_it_shares
    overlap = Gizbar.parse(fixture("mbank_retail/two_statements.sta"))
    shared = overlap.flat_map(&:transactions).map(&:idempotency_key)

    assert_equal 4, shared.size
    assert_equal shared, @statement.transactions.first(4).map(&:idempotency_key)
  end

  def test_split_payment_arrives_as_two_linked_entries
    groups = @statement.transaction_groups

    assert_equal({ 2 => 2, 1 => 1 }, groups.values.map(&:size).tally)
  end

  # The gross leg alone is the payment. The other leg is the bank moving the tax
  # portion to the holder's own tax account, so adding the two together gives
  # what was retained, not what the customer paid.
  def test_the_gross_leg_carries_the_whole_amount
    pair = @statement.transaction_groups.values.find { |g| g.size == 2 }
    gross = pair.find { |t| t.operation != :transfer_vat }
    tax = pair.find { |t| t.operation == :transfer_vat }

    assert_equal money("1263.37"), gross.money
    assert_predicate gross, :credit?
    assert_equal money("236.24"), tax.money
    assert_predicate tax, :debit?
    assert_equal gross.vat_money, tax.money
    assert_equal "FV 0002/2026", gross.invoice_number
  end

  def test_an_entry_with_no_counterparty_still_imports
    fee = @statement.transactions.find { |t| t.operation == :fee }

    assert_nil fee.counterparty_iban
    assert_nil fee.counterparty_name
    assert_equal "OPLATA MIESIECZNA ZA 07-2026", fee.title
    assert_predicate fee, :debit?
  end

  # A long name overflows its two 27 character slots and the address runs into
  # the same wrap, so what comes back is cut mid-word and already holds a
  # street. It is reported as written rather than repaired, and it is the reason
  # to match on the account rather than the name.
  def test_a_name_too_long_for_its_slots_is_reported_as_written
    entry = @statement.transactions.find { |t| t.money == money("1294.69") }

    assert_equal "WIELKIE PRZEDSIĘBIORSTWO HANDLOWE SPÓŁKA AKCYJNA UL. N",
                 entry.counterparty_name
    assert_equal 54, entry.counterparty_name.length
  end

  def test_no_entry_was_left_without_provenance
    @statement.transactions.each do |entry|
      assert_equal :mt940, entry.source_format
      assert_equal :mbank_retail, entry.source_dialect
      assert_equal Gizbar::VERSION, entry.gizbar_version
      refute_empty entry.raw
    end
  end
end

class ParseTest < Minitest::Test
  def test_returns_statements_not_a_flat_list_of_entries
    statements = Gizbar.parse(fixture("mbank_retail/statement.sta"))

    assert_kind_of Array, statements
    assert_kind_of Gizbar::Statement, statements.first
  end

  def test_detects_the_dialect_from_the_descriptions
    assert_equal :mbank_retail, Gizbar.parse(fixture("mbank_retail/statement.sta")).first.source_dialect
  end

  def test_falls_back_to_generic_for_a_bank_with_no_dialect
    assert_equal :generic, Gizbar.parse(fixture("generic/statement.sta")).first.source_dialect
  end

  # Detection reads structure, and a statement can have too little of it to be
  # sure. Naming the dialect has to win over what was detected.
  def test_a_named_dialect_overrides_detection
    statement = Gizbar.parse(fixture("mbank_retail/statement.sta"), dialect: :generic).first

    assert_equal :generic, statement.source_dialect
    assert_nil statement.transactions.first.counterparty_iban
    assert_includes statement.transactions.first.title, "~00B160"
  end

  # Losing a counterparty name is survivable in a way that losing an entry is
  # not, so the wrong dialect degrades rather than raises: the statement still
  # imports, still balances, and still deduplicates.
  def test_the_wrong_dialect_degrades_rather_than_raising
    statement = Gizbar.parse(fixture("mbank_retail/statement.sta"), dialect: :generic).first

    assert_equal 11, statement.transactions.size
    assert_predicate statement, :balanced?
    assert_equal 11, statement.transactions.map(&:idempotency_key).uniq.size
  end

  # mBank's retail export writes D where an account is in funds and C where it
  # is overdrawn. Every entry in such a file is correct; only its first and last
  # line are wrong, and the tell is a delta of exactly twice the net movement.
  #
  # The fixture opened at 1000,00, took in 500,00, paid out 880,00 and closed at
  # 620,00 - written with both markers the wrong way round.
  def test_refuses_an_inverted_pair_of_balances_by_default
    error = assert_raises(Gizbar::UnbalancedStatementError) do
      Gizbar.parse(fixture("mbank_retail/inverted_balances.sta"))
    end

    assert_predicate error.statement, :balances_inverted?
    assert_equal money("-760.00"), error.statement.balance_delta
  end

  def test_reads_an_inverted_pair_the_other_way_round_when_asked
    statement = Gizbar.parse(fixture("mbank_retail/inverted_balances.sta"),
                             correct_inverted_balances: true).first

    assert_predicate statement, :balanced?
    assert_equal money("1000.00"), statement.opening_balance.signed_money
    assert_equal money("620.00"), statement.closing_balance.signed_money
  end

  # The corrected balances are this library's reading, not the bank's, and
  # anything storing them has to be able to tell the difference.
  def test_says_when_it_corrected_the_balances
    corrected = Gizbar.parse(fixture("mbank_retail/inverted_balances.sta"),
                             correct_inverted_balances: true).first
    sound = Gizbar.parse(fixture("mbank_retail/statement.sta")).first

    assert corrected.balances_corrected
    refute sound.balances_corrected
  end

  # The option is not a way to stop caring whether a statement adds up. A delta
  # that is anything other than twice the movement can still be a lost entry,
  # and that has to keep failing.
  def test_still_refuses_a_statement_that_is_merely_unbalanced
    assert_raises(Gizbar::UnbalancedStatementError) do
      Gizbar.parse(fixture("mbank_retail/unbalanced.sta"), correct_inverted_balances: true)
    end
  end

  # A sound statement must come through untouched whatever the option says,
  # because the correction is reached only from balances_inverted?, which no
  # sound statement satisfies.
  def test_leaves_a_sound_statement_alone
    with_option = Gizbar.parse(fixture("mbank_retail/statement.sta"), correct_inverted_balances: true).first
    without = Gizbar.parse(fixture("mbank_retail/statement.sta")).first

    assert_equal without.opening_balance, with_option.opening_balance
    assert_equal without.closing_balance, with_option.closing_balance
    refute with_option.balances_corrected
  end

  # Entries are evidence, not opinion: the correction is about the two balance
  # lines and must never touch what the bank said the money did.
  def test_never_touches_the_entries
    corrected = Gizbar.parse(fixture("mbank_retail/inverted_balances.sta"),
                             correct_inverted_balances: true).first

    assert_equal [money("500.00"), money("-880.00")], corrected.transactions.map(&:signed_money)
  end
end
