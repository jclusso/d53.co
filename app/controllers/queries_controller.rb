class QueriesController < ApplicationController
  include LimitsLookups
  include RunsTraces

  VIEWS = %w[table json zone].freeze

  before_action :set_query, only: :show
  before_action :set_owned_query, only: :destroy

  def index
    @recent = SessionHistory.recent(
      session.id.to_s, limit: params[:limit].to_i.clamp(25, 500)
    )
    @search = Search.after(@recent)
  end

  def show
    @search = Search.new(@query.slice(:domain, :type, :server))
    @answer = @query.answer
    @view = [params[:view], session[:query_view]].find do |view|
      VIEWS.include?(view)
    end || VIEWS.first
    session[:query_view] = @view
  end

  def create
    search.session_id = ensure_session_id

    if (result = search.run)
      redirect_to result
    else
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    @query.destroy!

    redirect_to root_path
  end

  private

  def set_query
    @query = Query.find(params[:id])
  end

  def set_owned_query
    @query = Query.ungrouped.for_session(session.id.to_s).find(params[:id])
  end

  def search
    @search ||= Search.new(params.require(:query).permit(:domain, :type, :server))
  end

  def lookup_cost
    search.cost
  end
end
