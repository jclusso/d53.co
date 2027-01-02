class RedirectController < ApplicationController
  include LimitsLookups
  include RefusesPrefetch
  include RendersAnswers

  def create
    query = Query.new(params.permit(:server, :type, :domain_name))
    query.server ||= 'Cloudflare' unless params[:server]
    query.session_id = ensure_session_id unless api_request?

    if query.valid?
      query.do_dns_lookup!
      query.save

      api_request? ? render_answer(query.answer) : redirect_to(query_path(query))
    elsif api_request?
      render_api_error(
        query.errors.full_messages.to_sentence, status: :unprocessable_content
      )
    else
      not_found
    end
  end
end
