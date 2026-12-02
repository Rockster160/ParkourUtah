 require 'net/http'
class IndexController < ApplicationController
  before_action :still_signed_in
  before_action :validate_user_signed_in, only: [:can_receive_sms]
  skip_before_action :verify_authenticity_token

  # Twilio forwards these along after it has already lifted its own opt-out.
  OPT_IN_KEYWORDS = %w(START YES UNSTOP).freeze

  def can_receive_sms
    user = user_to_unblock
    if user.nil?
      return redirect_back fallback_location: account_path, alert: "You are not authorized to do that."
    end

    user.update(can_receive_sms: true)
    num = user.phone_number
    msg = "Thank you! You will once again be able to receive text message notifications from ParkourUtah."
    Message.text.create(body: msg, chat_room_name: num, sent_from_id: 0).deliver
    redirect_back fallback_location: account_path
  end

  # Every failed request lands on these pages in the format it originally asked
  # for, so a crawler's /robots.txt arrives wanting text. The pages only exist as
  # HTML, and the status comes from the error route ("/404", "/422") that Rails
  # forwarded to, so a missing page is not reported to crawlers as a 200.
  def page_not_found
    @protocol = "404"
    render formats: :html, status: request.path_info.delete_prefix("/").to_i
  end

  def page_broken
    @protocol = "500"
    render formats: :html, status: :internal_server_error
  end

  def index
    @instructors = User.instructors.where(should_display_on_front_page: true)

    future_events = EventSchedule.in_the_future
    @cities = future_events.pluck(:city).uniq.sort
  end

  def update_notifications
    current_user.notifications.blow!
    if params[:notify].present?
      params[:notify].each do |attribute, value|
        current_user.notifications.update(attribute => true)
      end
    end
    redirect_to account_path(anchor: "notifications")
  end

  def receive_sms
    raw_number = params["From"].gsub(/[^0-9]/, "").last(10)
    body = params["Body"].to_s
    Message.text.create(body: body, chat_room_name: raw_number)
    if OPT_IN_KEYWORDS.include?(body.squish.upcase)
      User.by_phone_number(raw_number).first.try(:update, can_receive_sms: true)
    end
    head :ok
  end

  def update
    update_address
    update_phone
    redirect_to account_path
  end

  def contact
    success = false
    if /\(\d{3}\) \d{3}-\d{4}/ =~ params[:phone] && blacklisted_body?
      flash[:notice] = "Thanks! We'll have somebody get in contact with you shortly."
      success = true
    end
    contact_request = ContactRequest.create(
      user_agent: request.env['HTTP_USER_AGENT'],
      phone: params[:phone],
      name: params[:name],
      email: params[:email],
      body: params[:comment],
      success: success
    )
    phone_digits = params[:phone]&.split('')&.map {|x| x[/\d+/]}.try(:join) || 0
    if !blacklisted_body? && ((phone_digits.length >= 7 && phone_digits.length <= 10) || success)
      contact_request.log_message
      contact_request.notify_slack
    end
    redirect_to root_path
  end

  def contact_page
  end

  def unsubscribe
    if params[:type].present? &&  params[:id].present?
      @unsubscribe_type = params[:type].try(:to_sym)
      user_id = params[:id]
    elsif params[:unsubscribe_code].present?
      begin
        unsubscribe_params = Rack::Utils.parse_nested_query(Base64.urlsafe_decode64(params[:unsubscribe_code] || ''))
        @unsubscribe_type = unsubscribe_params['unsubscribe'].try(:to_sym) || :all
        user_id = unsubscribe_params['user_id'].try(:to_i)
      rescue StandardError
      end
    end
    @user = User.find(user_id) if user_id.present?
  end

  def unsubscribe_email
    email = params[:email]
    user = User.find_by_email(email)

    if user.nil? || user.unsubscribe_from(params[:unsubscribe_type].try(:to_sym) || :all)
      redirect_to root_path, notice: "We will no longer send emails to that address."
    else
      redirect_to unsubscribe_email_path, alert: "Failed to unsubscribe."
    end
  end

  private

  # The "Text Me!" button lives on both a member's own account page and on the
  # admin page for someone else, so it names the user it is about. Anyone may
  # unblock themselves; only an admin may unblock another member.
  def user_to_unblock
    requested_id = params[:user_id]
    return current_user if requested_id.blank? || requested_id.to_i == current_user.id
    return nil unless current_user.is_admin?
    User.find_by(id: requested_id)
  end

  def update_phone
    if params[:phone_number]
      current_user.phone_number = params[:phone_number]
      if current_user.save
        flash[:notice] = "Your phone number has been successfully updated!"
      else
        flash[:alert] = current_user.errors.full_messages.first
      end
    end
  end

  def update_address
    current_user.address ||= Address.new
    if params[:address]
      current_user.address.update(params[:address].permit(:line1, :line2, :city, :state, :zip))
      if current_user.address.valid?
        flash[:notice] = "Your address has been successfully updated!"
      else
        flash[:alert] = "There was an error saving your address."
      end
    end
  end

  def blacklisted_body?
    @blacklisted ||= begin
      return true if params[:comment].nil?
      return true if params[:phone].split("").uniq.length <= 3
      return true if params[:name].include?("http://")
      body_blacklist.any? { |blacklist_string| params[:comment].include?(blacklist_string) }
    end
  end

  def body_blacklist
    [
      "business for At Least 1 year",
      "Cheap Coach",
      "Our Tiffany Jewellery Store",
      "Swiss Replica Watch",
      "Cheap Moncler jackets",
      "revolution in online promotion",
      "buy cs6 photoshop cheapest",
      "omasex.online",
      "deposito e investimento",
      "mp3dj.eu",
      "buy essay for college",
      "I love reading phorums posted here",
      "You have a product, service and have no customers?",
      "buy a cheap",
      "href=",
      "BusinessFund",
      "private loan",
      "Харьков",
      "Л",
      "л",
      "Viagra",
      "Pharmacy Express",
      "pharmacyoutlets",
      "pharmacyusa",
      "mostwellweb",
      "loceawake",
      "stop-menopause",
      "trade-24.info",
      "money train",
      "roulette",
      "blackjack",
      "online casino",
      "badmansino",
      "top-pharm",
      "webcamdirty",
      "free-dating",
      "We are not responsible for any financial loss",
      "This is your final notice to renew",
      "Talk With Web Visitor",
      "DOMAIN SERVICES",
      "dogloverclub",
      "complete selection of all Ray-Ban sunglasses",
      "digital marketing strategies",
      "DOMAINSERVICES",
      "Get yours here:"
    ]
  end

end
