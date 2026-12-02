require "rails_helper"

# Rails forwards every failed request to the error pages in the format it first
# asked for. Crawlers ask for robots.txt and favicons all day, so a page that
# only answered HTML turned each of those misses into a 500.
RSpec.describe "Error pages", type: :request do
  # BetterErrors is loaded in test and takes over crashes from local addresses,
  # so the requests come from outside, the way a real visitor's would.
  let(:visitor) { { "REMOTE_ADDR" => "203.0.113.9" } }

  around do |example|
    env_config = Rails.application.env_config
    original = env_config.slice(
      "action_dispatch.show_exceptions",
      "action_dispatch.show_detailed_exceptions",
    )
    env_config["action_dispatch.show_exceptions"] = :all
    env_config["action_dispatch.show_detailed_exceptions"] = false
    example.run
  ensure
    env_config.merge!(original)
  end

  it "answers a missing page with a 404 page and status" do
    get "/no-such-page", env: visitor

    expect(response).to have_http_status(:not_found)
    expect(response.media_type).to eq("text/html")
  end

  it "answers a missing text or image file with the 404 page rather than failing" do
    get "/no-such-file.txt", env: visitor
    expect(response).to have_http_status(:not_found)

    get "/no-such-icon.png", env: visitor
    expect(response).to have_http_status(:not_found)
  end

  it "keeps the 422 status when a request is rejected" do
    allow_any_instance_of(IndexController).to receive(:index) {
      raise ActionController::InvalidAuthenticityToken
    }

    get "/", env: visitor

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.media_type).to eq("text/html")
  end

  it "answers a crash with the 500 page whatever format was asked for" do
    allow_any_instance_of(IndexController).to receive(:index) { raise "boom" }

    get "/", env: visitor, headers: { "Accept" => "application/json" }

    expect(response).to have_http_status(:internal_server_error)
    expect(response.media_type).to eq("text/html")
  end
end
