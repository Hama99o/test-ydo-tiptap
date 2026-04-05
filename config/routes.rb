Rails.application.routes.draw do
  namespace :api do
    resources :documents, only: [:index, :show, :create] do
      member do
        patch :replace_content
      end
    end
  end

  # ActionCable mount
  mount ActionCable.server => "/cable"

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  get "up" => "rails/health#show", as: :rails_health_check

  # Serve the Vue SPA for all other routes
  root "pages#index"
end
