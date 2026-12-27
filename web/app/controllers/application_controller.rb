class ApplicationController < ActionController::Base
  # Browsers fetch pages again after the JavaScript changes.
  stale_when_importmap_changes

  before_action :authenticate_account!, unless: :devise_controller?
end
