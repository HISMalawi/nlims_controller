# frozen_string_literal: true

# Who collected the blood of an issued cross-match and when (the issuer is the trail's who_updated)
class AddBloodIssueDetailsToTestStatusTrails < ActiveRecord::Migration[7.1]
  def change
    change_table :test_status_trails, bulk: true do |t|
      t.string :collected_by
      t.datetime :collection_time
    end
  end
end
