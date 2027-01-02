# Gives each visitor one budget of lookups across every controller including it.
module LimitsLookups
  extend ActiveSupport::Concern

  # Counted in memory, so each machine keeps its own count and a restart clears
  # it. The default file store never deletes expired counts.
  STORE = ActiveSupport::Cache::MemoryStore.new
  LIMIT = 100
  PERIOD = 1.minute

  # Rails counts requests, so this counts the lookups each one runs instead.
  Budget = Data.define(:controller) do
    def increment(key, _amount, **)
      STORE.increment(key, controller.lookups_per_request, **)
    end
  end

  included do
    class_attribute :lookups_per_request, default: 1, instance_accessor: false

    rate_limit to: LIMIT, within: PERIOD, only: :create, store: Budget.new(self),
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
