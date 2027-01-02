# Keeps authoritative lookups from crowding out the rest. One sends many more
# queries than any other lookup and can take seconds. Include it after
# LimitsLookups, and define `requested_server`.
module RunsTraces
  extend ActiveSupport::Concern

  # How many lookups a trace uses up.
  COST = 10
  # Stands in for a controller in the budget, which already counted one lookup.
  Surcharge = Data.define(:lookups_per_request)

  included do
    rate_limit to: LimitsLookups::LIMIT, within: LimitsLookups::PERIOD,
               only: :create, if: :trace_requested?, scope: 'lookups',
               store: LimitsLookups::Budget.new(Surcharge.new(COST - 1)),
               by: -> { ClientAddress.new(request).to_s },
               with: :too_many_lookups

    rescue_from DNSTrace::Busy, with: :trace_busy
  end

  private

  def trace_requested?
    Query.authoritative?(requested_server)
  end

  def trace_busy
    response.headers['Retry-After'] = DNSTrace::Client::TOTAL_TIME.to_s
    response.headers['Cache-Control'] = 'no-store'
    render_trace_busy
  end

  def render_trace_busy
    render :trace_busy, formats: :html, status: :service_unavailable
  end
end
