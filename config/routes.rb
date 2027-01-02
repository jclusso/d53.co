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

  resources :overviews, only: %i[show destroy]

  resources :comparisons, only: %i[show destroy]

  resource :api_guide, only: :show, path: 'api'

  domain_name = /([^\/]+?)(?=\.json|\.html|$|\/)/
  type = Regexp.new([Search::ALL, *Query::TYPES].join('|'), 'i')
  get 'compare/:type/:domain_name' => 'redirect#create',
      server: Search::ALL,
      constraints: { type: type, domain_name: domain_name }, as: :compare

  get '(:server)/:type/:domain_name' => 'redirect#create',
      constraints: {
        server: Regexp.new(Query::SERVERS.keys.join('|'), 'i'),
        type: type,
        domain_name: domain_name
      }, as: :redirect

  # Explains a mistyped type or server to API clients, where browsers get a 404.
  # It matches most paths, so keep it last.
  constraints ->(request) { !LookupFormat.new(request).html? } do
    get 'compare/:type/:domain_name' => 'redirect#create',
        server: Search::ALL, domain_name: domain_name
    get '(:server)/:type/:domain_name' => 'redirect#create',
        domain_name: domain_name
  end
end
