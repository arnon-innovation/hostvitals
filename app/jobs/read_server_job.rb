class ReadServerJob < ApplicationJob
  # If the last job for this server has not finished yet, this one is not needed.
  limits_concurrency key: ->(server_id) { server_id }, duration: 1.minute, on_conflict: :discard

  # Deleted while the job was waiting or reading.
  discard_on ActiveRecord::RecordNotFound

  def perform(server_id)
    Server.find(server_id).read
  end
end
