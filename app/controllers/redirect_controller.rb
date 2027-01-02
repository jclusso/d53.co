class RedirectController < ApplicationController
  include LimitsLookups
  include RunsTraces
  include RendersAnswers

  # Runs before the limit so a refused prefetch doesn't count towards it.
  prepend_before_action :refuse_prefetch

  def create
    @query = Query.new(params.permit(:server, :type, :domain_name))
    @query.server ||= 'Cloudflare' unless params[:server]
    @query.session_id = ensure_session_id unless api_request?

    if @query.valid?
      @query.do_dns_lookup!
      @query.save

      api_request? ? render_answer(@query.answer) : redirect_to(query_path(@query))
    elsif api_request?
      render_api_error(
        @query.errors.full_messages.to_sentence, status: :unprocessable_content
      )
    else
      not_found
    end
  end

  private

  def requested_server
    params[:server]
  end

  # A lookup saves a row, so it waits for a real visit. Turbo sends
  # X-Sec-Purpose and browsers send Sec-Purpose, or Purpose in older versions.
  # A browser drops a prefetch that gets a 503 and asks again when visiting.
  def refuse_prefetch
    prefetch = %w[X-Sec-Purpose Sec-Purpose Purpose].any? do |header|
      request.headers[header].to_s.include?('prefetch')
    end
    return unless prefetch

    response.headers['Cache-Control'] = 'no-store'
    head :service_unavailable
  end
end
