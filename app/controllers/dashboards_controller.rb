class DashboardsController < ApplicationController
  include ShowsHistory

  def show
    find_history(%w[day hour week month])
    @reading = @server&.latest_reading
  end
end
