Rails.application.routes.draw do
  devise_for :accounts, path: "session", controllers: { sessions: "accounts/sessions", passwords: "accounts/passwords" }

  root "servers#index"
  resources :servers, only: %i[new create edit update destroy]

  # Answers 200 when the app runs, for monitoring.
  get "up" => "rails/health#show", as: :rails_health_check
end
