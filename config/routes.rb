Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get 'up' => 'rails/health#show', as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/*
  get 'service-worker' => 'rails/pwa#service_worker', as: :pwa_service_worker
  get 'manifest' => 'rails/pwa#manifest', as: :pwa_manifest

  # Defines the root path route ("/")
  root 'queries#index'
  resources :queries, only: %i[index create show destroy]

  resources :overviews, only: %i[create show destroy]

  get '(:server)/all/:domain_name' => 'overviews/shortcuts#create',
      constraints: {
        server: Regexp.new(Query::SERVERS.keys.join('|'), 'i'),
        domain_name: /([^\/]+?)(?=\.json|\.html|$|\/)/
      }, as: :overview_shortcut

  resource :api_guide, only: :show, path: 'api'

  domain_name = /([^\/]+?)(?=\.json|\.html|$|\/)/
  get '(:server)/:type/:domain_name' => 'redirect#create',
      constraints: {
        server: Regexp.new(Query::SERVERS.keys.join('|'), 'i'),
        type: Regexp.new(Query::TYPES.join('|'), 'i'),
        domain_name: domain_name
      }, as: :redirect

  # Explains a mistyped type or server to API clients, where browsers get a 404.
  # It matches most paths, so keep it last.
  get '(:server)/:type/:domain_name' => 'redirect#create',
      domain_name: domain_name,
      constraints: ->(request) { !LookupFormat.new(request).html? }
end
