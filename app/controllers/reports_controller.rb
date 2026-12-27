class ReportsController < ApplicationController
  include ShowsHistory

  def show
    find_history(%w[week day month])
    @reading = @server&.latest_reading
  end
end
