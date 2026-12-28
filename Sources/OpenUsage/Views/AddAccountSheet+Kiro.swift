import SwiftUI

/// Kiro's first sign-in step: the account Kiro signs in with.
struct KiroSignInStep: View {
    let flow: AddAccountFlow
    let provider: ProviderKind
    let cancel: () -> Void
    @State private var selection: KiroSignIn?

    var body: some View {
        SheetHeader(
            provider: provider,
            title: String(localized: "Sign In to \(provider.displayName)"),
            message: String(localized: "Choose how you sign in to Kiro.")
        )
        ChoiceList(items: KiroSignIn.allCases, selection: $selection, choose: { flow.choose($0) }) { signIn in
            switch signIn {
            case .google: Text("Sign In with Google")
            case .github: Text("Sign In with GitHub")
            case .builderID: Text("Sign In with AWS Builder ID")
            case .identityCenter: Text("Sign In with Your Organization")
            }
        }
        CancelRow(cancel: cancel)
    }
}

/// An organization's step: where its AWS IAM Identity Center signs in.
struct KiroOrganizationStep: View {
    @Bindable var flow: AddAccountFlow
    let provider: ProviderKind
    let cancel: () -> Void

    var body: some View {
        SheetHeader(
            provider: provider,
            title: String(localized: "Sign In to \(provider.displayName)"),
            message: String(localized: "Enter the start URL and region your organization uses for AWS IAM Identity Center.")
        )
        Form {
            Section {
                TextField("Start URL", text: $flow.kiroStartURL, prompt: Text(verbatim: "https://your-company.awsapps.com/start"))
                    .onSubmit { flow.continueToKiroOrganization() }
                TextField("Region", text: $flow.kiroRegion, prompt: Text(verbatim: "us-east-1"))
                    .onSubmit { flow.continueToKiroOrganization() }
            } footer: {
                Group {
                    if let errorMessage = flow.errorMessage {
                        ErrorText(errorMessage)
                    } else {
                        Text("Your administrator has both. Leave the region blank for us-east-1.")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.footnote)
            }
        }
        .inlineGroupedForm()
        SheetButtons(
            secondary: SheetAction(title: String(localized: "Back"), shortcut: .cancelAction, action: cancel),
            primary: SheetAction(title: String(localized: "Continue")) { flow.continueToKiroOrganization() }
        )
        .padding(.bottom, 20)
    }
}

/// The Kiro profile an organization account reads, when it has several.
struct KiroProfileStep: View {
    let flow: AddAccountFlow
    let provider: ProviderKind
    let cancel: () -> Void
    @State private var selection: Int?

    var body: some View {
        SheetHeader(
            provider: provider,
            title: String(localized: "Choose a Kiro Profile"),
            message: String(localized: "Your organization has more than one Kiro profile. Choose the one to show.")
        )
        if case .choice(let options) = flow.prompt {
            ChoiceList(items: Array(options.indices), selection: $selection, choose: { flow.submitChoice($0) }) { index in
                Text(verbatim: options[index])
            }
        }
        CancelRow(cancel: cancel)
    }
}
