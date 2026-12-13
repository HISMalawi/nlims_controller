# frozen_string_literal: true

# Reference ranges such as a sperm count (in the millions) do not fit in
# decimal(10,3), which stops the test catalog sync from master NLIMS with
# "Out of range value for column 'range_lower'". Match the 18,4 used for
# result ranges on test_results.
class WidenMeasureRangesPrecision < ActiveRecord::Migration[7.1]
  def up
    change_table :measure_ranges, bulk: true do |t|
      t.change :range_lower, :decimal, precision: 18, scale: 4
      t.change :range_upper, :decimal, precision: 18, scale: 4
    end
  end

  # Fails if a range of 10,000,000 or more has been saved since
  def down
    change_table :measure_ranges, bulk: true do |t|
      t.change :range_lower, :decimal, precision: 10, scale: 3
      t.change :range_upper, :decimal, precision: 10, scale: 3
    end
  end
end
