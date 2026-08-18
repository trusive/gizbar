require "test_helper"

class StatementTest < Minitest::Test
  def test_totals_split_by_direction
    statement = build_statement(transactions: [
                                  build_transaction(amount: "1230.00", credit_debit: :credit),
                                  build_transaction(amount: "1263.37", credit_debit: :credit),
                                  build_transaction(amount: "236.24", credit_debit: :debit)
                                ])

    assert_equal money("2493.37"), statement.credit_total
    assert_equal money("236.24"), statement.debit_total
    assert_equal money("2257.13"), statement.net_total
  end

  def test_totals_are_zero_on_an_empty_statement
    statement = build_statement(transactions: [])

    assert_equal money(0), statement.credit_total
    assert_equal money(0), statement.debit_total
    assert_predicate statement, :balanced?
  end

  # The signature of the real mBank export this was written for: 1625 entries,
  # every one of them present, and a pair of balances that says the account
  # moved 1 014 549,59 the other way. A delta of twice the movement can only
  # come from the balances, so the message must not send anyone hunting for a
  # transaction that is not missing.
  def test_reports_balances_that_move_the_opposite_way_to_the_entries
    statement = build_statement(
      opening_balance: build_balance(amount: "381492.21", credit_debit: :debit),
      closing_balance: build_balance(amount: "633057.38", credit_debit: :credit),
      transactions: [build_transaction(amount: "1014549.59", credit_debit: :debit)]
    )

    refute_predicate statement, :balanced?
    assert_predicate statement, :balances_inverted?
    assert_equal money("1014549.59"), statement.claimed_movement
    assert_equal money("-2029099.18"), statement.balance_delta
  end

  # Flipping both markers and swapping the two balances between their slots
  # negate the pair identically, so both make the statement add up - and they
  # leave different balances behind. That is why this reports the fault and
  # does not repair it.
  def test_either_repair_of_an_inverted_pair_balances
    entries = [build_transaction(amount: "1014549.59", credit_debit: :debit)]

    markers_flipped = build_statement(
      opening_balance: build_balance(amount: "381492.21", credit_debit: :credit),
      closing_balance: build_balance(amount: "633057.38", credit_debit: :debit),
      transactions: entries
    )
    slots_swapped = build_statement(
      opening_balance: build_balance(amount: "633057.38", credit_debit: :credit),
      closing_balance: build_balance(amount: "381492.21", credit_debit: :debit),
      transactions: entries
    )

    assert_predicate markers_flipped, :balanced?
    assert_predicate slots_swapped, :balanced?
    refute_equal markers_flipped.closing_balance.signed_money, slots_swapped.closing_balance.signed_money
  end

  # A lost entry is the other reading of a large delta, and the one this must
  # not be confused with.
  def test_a_dropped_entry_is_not_an_inverted_pair
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :credit),
      closing_balance: build_balance(amount: "150.00", credit_debit: :credit),
      transactions: [build_transaction(amount: "100.00", credit_debit: :credit)]
    )

    refute_predicate statement, :balanced?
    refute_predicate statement, :balances_inverted?
  end

  def test_a_statement_that_adds_up_is_never_inverted
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :debit),
      closing_balance: build_balance(amount: "0", credit_debit: :debit),
      transactions: []
    )

    refute_predicate statement, :balances_inverted?
  end

  def test_balances_when_the_arithmetic_holds
    statement = build_statement(
      opening_balance: build_balance(amount: "100.00", credit_debit: :credit),
      closing_balance: build_balance(amount: "90.00", credit_debit: :credit),
      transactions: [build_transaction(amount: "10.00", credit_debit: :debit)]
    )

    assert_predicate statement, :balanced?
    assert_equal money(0), statement.balance_delta
  end

  # A sweep account is the case where the check is worth having and also the
  # easiest one to pass by accident: everything in goes straight back out, so
  # both balances are zero and only the entries in between prove anything.
  def test_balances_when_everything_nets_to_zero
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :debit),
      closing_balance: build_balance(amount: "0", credit_debit: :debit),
      transactions: [
        build_transaction(amount: "709280.90", credit_debit: :credit),
        build_transaction(amount: "709280.90", credit_debit: :debit)
      ]
    )

    assert_predicate statement, :balanced?
  end

  def test_a_dropped_transaction_shows_up_as_its_own_amount
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :credit),
      closing_balance: build_balance(amount: "150.00", credit_debit: :credit),
      transactions: [build_transaction(amount: "100.00", credit_debit: :credit)]
    )

    refute_predicate statement, :balanced?
    assert_equal money("-50.00"), statement.balance_delta
  end

  # The failure this is really guarding against: MT940 marks a reversal with RC
  # or RD, and reading the C in RC while ignoring the R books a refund as an
  # incoming payment. The delta is twice the amount, which is what tells the two
  # cases apart.
  def test_a_flipped_sign_shows_up_as_twice_the_amount
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :credit),
      closing_balance: build_balance(amount: "100.00", credit_debit: :debit),
      transactions: [build_transaction(amount: "100.00", credit_debit: :credit)]
    )

    assert_equal money("200.00"), statement.balance_delta
  end

  # Summing 498 amounts as Float leaves a residue of about 2.5e-12 on the file
  # this dialect was written against, which is enough to fail the check. Every
  # amount is BigDecimal so that the check answers the question it was asked.
  def test_many_small_amounts_sum_exactly
    amounts = %w[0.10 0.20 0.30 0.40 0.50 0.60 0.70]
    statement = build_statement(
      opening_balance: build_balance(amount: "0", credit_debit: :credit),
      closing_balance: build_balance(amount: "2.80", credit_debit: :credit),
      transactions: amounts.map { |a| build_transaction(amount: BigDecimal(a), credit_debit: :credit) }
    )

    assert_predicate statement, :balanced?
  end

  def test_transaction_groups_ignore_ungrouped_entries
    gross = build_transaction(group_key: "abc", amount: "1263.37", credit_debit: :credit)
    vat = build_transaction(group_key: "abc", amount: "236.24", credit_debit: :debit,
                            operation: :transfer_vat)
    alone = build_transaction(group_key: nil)

    statement = build_statement(transactions: [gross, vat, alone])

    assert_equal ["abc"], statement.transaction_groups.keys
    assert_equal [gross, vat], statement.transaction_groups.fetch("abc")
  end

  def test_positional_construction_is_refused
    error = assert_raises(ArgumentError) { Gizbar::Statement.new("PL2210000001000000000000000001") }

    assert_match(/keyword arguments only/, error.message)
  end

  # A count is an exact question; a ratio is a Float and 1/3 has no exact
  # answer. The count is what is stored and the ratio is derived from it.
  def test_reports_undecomposed_descriptions_as_a_count
    statement = build_statement(transactions: Array.new(3) { build_transaction }, unparsed_count: 1)

    assert_equal 1, statement.unparsed_count
    assert_in_delta(1.0 / 3, statement.unparsed_ratio)
  end

  def test_the_ratio_is_zero_on_an_empty_statement
    assert_in_delta 0.0, build_statement(transactions: []).unparsed_ratio
  end
end
