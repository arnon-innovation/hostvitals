# What one agent answered at one time. The values are described in api/openapi.yaml; null means "not known".
class Reading < ApplicationRecord
  belongs_to :server
end
