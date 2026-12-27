# What one agent answered at one time. The values are described in api/openapi.yaml; null means "not known".
class Reading < ApplicationRecord
  belongs_to :server

  # The newest reading of each server. Server#store gives both rows the same time.
  scope :latest, -> { joins(:server).where("readings.read_at = servers.last_read_at") }

  def cpu = snapshot["cpu"]
  def memory = snapshot["memory"]
  def load = snapshot["load"]
  def disks = snapshot["disks"]
  def network = snapshot["network"]
  def io = snapshot["io"]

  def fullest_disk
    disks&.select { |disk| disk["usedRatio"] }&.max_by { |disk| disk["usedRatio"] }
  end
end
