class ApplicationController < ActionController::Base
  # Browsers fetch pages again after the JavaScript changes.
  stale_when_importmap_changes

  before_action :authenticate_account!, unless: :devise_controller?
  around_action :use_time_zone_of_browser

  private

  # app/javascript/application.js sets this cookie. Until then, and for names nobody knows, times are in UTC.
  def use_time_zone_of_browser(&)
    Time.use_zone(ActiveSupport::TimeZone[cookies[:time_zone].to_s] || "UTC", &)
  end
end
