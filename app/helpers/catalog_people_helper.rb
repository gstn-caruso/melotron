module CatalogPeopleHelper
  def screen_person_credit(person, group:)
    label = if person["role"].present?
      t("metadata.credit_role", name: person.fetch("name"), role: person.fetch("role"))
    else
      person.fetch("name")
    end
    return label unless ScreenPersonIdentity::ROLES.include?(group) && (identity = ScreenPersonIdentity.from_credit(person))

    link_to label, catalog_person_path(provider: identity.provider, id: identity.id),
      class: "person-credit-link", id: "person-#{group}-#{identity.provider}-#{identity.id}"
  end
end
