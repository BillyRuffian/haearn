class AppleHealthWeightImport < ApplicationRecord
  belongs_to :user
  belongs_to :body_metric, optional: true
end
