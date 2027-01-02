# For GET requests that run a lookup. It saves a row, so it waits for a real
# visit.
module RefusesPrefetch
  extend ActiveSupport::Concern

  included do
    # Runs before the limit so a refused prefetch doesn't count towards it.
    prepend_before_action :refuse_prefetch
  end

  private

  # Turbo sends X-Sec-Purpose and browsers send Sec-Purpose, or Purpose in older
  # versions. A browser drops a prefetch that gets a 503 and asks again when
  # visiting.
  def refuse_prefetch
    prefetch = %w[X-Sec-Purpose Sec-Purpose Purpose].any? do |header|
      request.headers[header].to_s.include?('prefetch')
    end
    return unless prefetch

    response.headers['Cache-Control'] = 'no-store'
    head :service_unavailable
  end
end
