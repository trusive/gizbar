require "test_helper"

class UnbalancedStatementErrorTest < Minitest::Test
  def setup
    @statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0"), credit_debit: :credit),
      closing_balance: build_balance(amount: BigDecimal("150.00"), credit_debit: :credit),
      transactions: [build_transaction(amount: BigDecimal("100.00"), credit_debit: :credit)]
    )
    @error = Gizbar::UnbalancedStatementError.new(@statement)
  end

  def test_carries_the_statement_so_it_can_be_inspected
    assert_same @statement, @error.statement
  end

  def test_message_names_the_account_and_the_delta
    assert_match(/PL2210000001000000000000000001/, @error.message)
    assert_match(/delta -50.0 PLN/, @error.message)
    assert_match(/1 transactions/, @error.message)
  end

  def test_is_rescuable_as_a_gizbar_error
    assert_kind_of Gizbar::Error, @error
  end

  # A delta this size reads as a lost entry, and saying nothing would send
  # someone through the entries looking for one that is not missing.
  def test_message_names_an_inverted_pair_of_balances
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("381492.21"), credit_debit: :debit),
      closing_balance: build_balance(amount: BigDecimal("633057.38"), credit_debit: :credit),
      transactions: [build_transaction(amount: BigDecimal("1014549.59"), credit_debit: :debit)]
    )

    message = Gizbar::UnbalancedStatementError.new(statement).message

    assert_match(/opposite of the entries/, message)
    assert_match(/every entry is present/, message)
  end

  # The plain unbalanced case says nothing about inversion, because it is not
  # what happened.
  def test_message_stays_quiet_when_the_pair_is_not_inverted
    refute_match(/opposite of the entries/, @error.message)
  end
end
