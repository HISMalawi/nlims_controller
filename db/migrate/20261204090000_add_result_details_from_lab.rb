# frozen_string_literal: true

# Details IBLIS prints on its patient report that NLIMS used to drop: the
# reference range used for each result, why a sample or test was rejected,
# test remarks, and culture work (organisms grown and their AST).
class AddResultDetailsFromLab < ActiveRecord::Migration[7.1]
  def change
    change_table :test_results, bulk: true do |t|
      t.decimal :range_lower, precision: 18, scale: 4
      t.decimal :range_upper, precision: 18, scale: 4
      t.string :range_value
      t.string :range_interpretation
    end

    %i[test_status_trails specimen_status_trails].each do |table|
      change_table table, bulk: true do |t|
        t.text :status_reason
        t.string :person_talked_to
      end
    end

    add_column :tests, :remarks, :text
    add_column :drug_susceptibilities, :mic, :string
  end
end
