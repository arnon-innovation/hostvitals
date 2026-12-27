# The emails of an Alert. See there for when they are sent.
class AlertMailer < ApplicationMailer
  helper ValuesHelper, AlertsHelper

  before_action do
    @alert, @disk, @problem = params.values_at(:alert, :disk, :problem)
    @server = @alert.server
    @name = one_line(@server.name)
    @mount = one_line(@alert.mount)
  end

  default to: -> { @server.account.email }

  def not_read = mail(subject: "#{@name} cannot be read")
  def read_again = mail(subject: "#{@name} can be read again")
  def disk_full = mail(subject: "#{@name}: the disk #{@mount} is almost full")
  def disk_fine = mail(subject: "#{@name}: the disk #{@mount} has space again")
  def disk_gone = mail(subject: "#{@name}: the disk #{@mount} is gone")

  private

  # The agent names the disks, so a name could hold anything.
  def one_line(text) = text.to_s.squish.truncate(100)
end
