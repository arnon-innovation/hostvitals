# Something is wrong with a server. The owner gets one email when it starts and one when it ends.
#
# Server calls after_failure and after_reading while it holds a lock on its own row, so no event starts twice.
# Solid Queue keeps the emails in the same database, so they are saved together with the event, or not at all.
class Alert < ApplicationRecord
  FAILED_READS = 3 # in a row
  DISK_FULL = 0.8
  # Lower than DISK_FULL, or a disk that goes back and forth around it would send an email every minute.
  DISK_FINE = 0.75

  belongs_to :server

  scope :current, -> { where(ended_at: nil) }

  def self.after_failure(server)
    return if server.failed_reads < FAILED_READS || server.alerts.current.exists?(kind: "not_read")

    start(server, "not_read", problem: server.problem)
  end

  # disks is nil when the agent could not read them. Then nothing is known, and their alerts stay as they are.
  def self.after_reading(server, disks)
    not_read, full = server.alerts.current.partition { |alert| alert.kind == "not_read" }
    not_read.each { |alert| alert.finish(:read_again) }
    return if disks.nil?

    disks = disks.index_by { |disk| disk["mount"].to_s }
    full.each do |alert|
      disk = disks[alert.mount]
      if disk.nil?
        alert.finish(:disk_gone)
      elsif disk["usedRatio"] && disk["usedRatio"] < DISK_FINE
        alert.finish(:disk_fine, disk:)
      end
    end
    disks.except(*full.map(&:mount)).each do |mount, disk|
      start(server, "disk_full", mount:, disk:) if full?(disk)
    end
  end

  def self.full?(disk) = disk["usedRatio"].to_f >= DISK_FULL

  def self.start(server, kind, mount: nil, **facts)
    server.alerts.create!(kind:, mount:, started_at: Time.current).tell(kind, **facts)
  end
  private_class_method :start

  def finish(email, **facts)
    update!(ended_at: Time.current)
    tell(email, **facts)
  end

  # facts: what the email says that may have changed by the time it is sent.
  def tell(email, **facts) = AlertMailer.with(alert: self, **facts).public_send(email).deliver_later
end
