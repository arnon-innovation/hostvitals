# Runs every minute, as config/recurring.yml says. Each server gets its own job, so a slow one holds up no other.
class ReadServersJob < ApplicationJob
  def perform
    ActiveJob.perform_all_later(Server.ids.map { |id| ReadServerJob.new(id) })
  end
end
