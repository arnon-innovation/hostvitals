# Runs every day, as config/recurring.yml says.
class RemoveOldValuesJob < ApplicationJob
  KEEP = 30.days

  def perform
    old = ...KEEP.ago
    # One server at a time, because the index starts with the server. Small steps, so nothing waits long.
    Server.ids.each { |id| Reading.where(server_id: id, read_at: old).in_batches(of: 5_000).delete_all }
    Alert.where(ended_at: old).delete_all
  end
end
