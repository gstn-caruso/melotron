class AddTransportFailureReviewToResearchAttempts < ActiveRecord::Migration[8.1]
  def change
    add_column :public_work_research_attempts, :reviewed_at, :datetime
    add_column :public_work_research_attempts, :reviewed_failure_code, :string
  end
end
