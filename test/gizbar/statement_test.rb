require "test_helper"

class StatementTest < Minitest::Test
  def test_totals_split_by_direction
    statement = build_statement(transactions: [
                                  build_transaction(amount: BigDecimal("1230.00"), credit_debit: :credit),
                                  build_transaction(amount: BigDecimal("1263.37"), credit_debit: :credit),
                                  build_transaction(amount: BigDecimal("236.24"), credit_debit: :debit)
                                ])

    assert_equal BigDecimal("2493.37"), statement.credit_total
    assert_equal BigDecimal("236.24"), statement.debit_total
    assert_equal BigDecimal("2257.13"), statement.net_total
  end

  def test_totals_are_zero_on_an_empty_statement
    statement = build_statement(transactions: [])

    assert_equal BigDecimal("0"), statement.credit_total
    assert_equal BigDecimal("0"), statement.debit_total
    assert_predicate statement, :balanced?
  end

  def test_balances_when_the_arithmetic_holds
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("100.00"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("90.00"), credit_debit: :credit),
      transactions: [build_transaction(amount: BigDecimal("10.00"), credit_debit: :debit)]
    )

    assert_predicate statement, :balanced?
    assert_equal BigDecimal("0"), statement.balance_delta
  end

  # A sweep account is the case where the check is worth having and also the
  # easiest one to pass by accident: everything in goes straight back out, so
  # both balances are zero and only the entries in between prove anything.
  def test_balances_when_everything_nets_to_zero
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :debit),
      closing_balance: build_balance(amount: BigDecimal("0"), credit_debit: :debit),
      transactions: [
        build_transaction(amount: BigDecimal("709280.90"), credit_debit: :credit),
        build_transaction(amount: BigDecimal("709280.90"), credit_debit: :debit)
      ]
    )

    assert_predicate statement, :balanced?
  end

  def test_a_dropped_transaction_shows_up_as_its_own_amount
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("150.00"), credit_debit: :credit),
      transactions: [build_transaction(amount: BigDecimal("100.00"), credit_debit: :credit)]
    )

    refute_predicate statement, :balanced?
    assert_equal BigDecimal("-50.00"), statement.balance_delta
  end

  # The failure this is really guarding against: MT940 marks a reversal with RC
  # or RD, and reading the C in RC while ignoring the R books a refund as an
  # incoming payment. The delta is twice the amount, which is what tells the two
  # cases apart.
  def test_a_flipped_sign_shows_up_as_twice_the_amount
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("100.00"), credit_debit: :debit),
      transactions: [build_transaction(amount: BigDecimal("100.00"), credit_debit: :credit)]
    )

    assert_equal BigDecimal("200.00"), statement.balance_delta
  end

  # Summing 498 amounts as Float leaves a residue of about 2.5e-12 on the file
  # this dialect was written against, which is enough to fail the check. Every
  # amount is BigDecimal so that the check answers the question it was asked.
  def test_many_small_amounts_sum_exactly
    amounts = %w[0.10 0.20 0.30 0.40 0.50 0.60 0.70]
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("2.80"), credit_debit: :credit),
      transactions: amounts.map { |a| build_transaction(amount: BigDecimal(a), credit_debit: :credit) }
    )

    assert_predicate statement, :balanced?
  end

  def test_transaction_groups_ignore_ungrouped_entries
    gross = build_transaction(group_key: "abc", amount: BigDecimal("1263.37"), credit_debit: :credit)
    vat = build_transaction(group_key: "abc", amount: BigDecimal("236.24"), credit_debit: :debit,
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
end
