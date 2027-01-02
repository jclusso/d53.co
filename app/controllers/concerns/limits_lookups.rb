# Gives each visitor one budget of lookups across every controller including it.
module LimitsLookups
  extend ActiveSupport::Concern

  # Counted in memory, so each machine keeps its own count and a restart clears
  # it. The default file store never deletes expired counts.
  STORE = ActiveSupport::Cache::MemoryStore.new
  LIMIT = 100
  PERIOD = 1.minute

  included do
    rate_limit to: LIMIT, within: PERIOD, only: :create, store: STORE,
               scope: 'lookups', by: -> { ClientAddress.new(request).to_s },
               with: :too_many_lookups
  end

  private

  def too_many_lookups
    response.headers['Retry-After'] = PERIOD.to_i.to_s
    render_too_many_lookups
  end

  def render_too_many_lookups
    render :too_many_lookups, formats: :html, status: :too_many_requests
  end
end
