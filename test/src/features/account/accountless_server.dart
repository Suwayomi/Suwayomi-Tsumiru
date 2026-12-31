/// The GraphQL errors a server without accounts, such as v2.4.2373, answers to
/// a [query] of the `user` field. It validates the whole document, so a
/// fragment on a type it does not have adds an error of its own.
List<String> accountlessServerErrors(String query) => [
  "Validation error (FieldUndefined@[user]) : Field 'user' in type 'Query' is undefined",
  if (RegExp(r'\bon\s+UserType\b').hasMatch(query))
    "Validation error (UnknownType) : Unknown type 'UserType'",
];
