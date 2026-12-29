import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var field: Int?

    var body: some View {
        ZStack {
            Wall()
            ScrollView {
                VStack(spacing: 22) {
                    Bulb(lit: !email.isEmpty && !password.isEmpty, searching: busy).frame(width: 170, height: 230).padding(.top, 24)
                    VStack(spacing: 8) {
                        Text("Connect your camera").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Look.ink)
                        Text("Sign in once with the account you use in YI IoT. After that, video comes straight from the camera to this iPhone.")
                            .font(.subheadline).foregroundStyle(Look.quiet).multilineTextAlignment(.center)
                    }
                    VStack(spacing: 0) {
                        TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($field, equals: 0).submitLabel(.next).onSubmit { field = 1 }.frame(minHeight: 52).padding(.horizontal, 16)
                        Divider().padding(.leading, 16)
                        SecureField("Password", text: $password).textContentType(.password)
                            .focused($field, equals: 1).submitLabel(.go).onSubmit(go).frame(minHeight: 52).padding(.horizontal, 16)
                    }
                    .foregroundStyle(Look.ink).background(Look.raised, in: .rect(cornerRadius: 16))
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle.fill").font(.subheadline).foregroundStyle(Look.ink)
                            .frame(maxWidth: .infinity, alignment: .leading).transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Button(action: go) { if busy { ProgressView().tint(.white) } else { Text("Find my camera") } }
                        .buttonStyle(Solid()).disabled(busy || email.isEmpty || password.isEmpty)
                    Label("Your password goes only to YI's servers and is never saved.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(Look.quiet)
                }
                .padding(.horizontal, 24).padding(.bottom, 24).frame(maxWidth: 480).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively).scrollBounceBehavior(.basedOnSize)
        }
        .animation(.smooth, value: problem)
    }
    private func go() {
        guard !busy, !email.isEmpty, !password.isEmpty else { return }
        busy = true; problem = nil; field = nil
        Task {
            do { try await model.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password); password = "" }
            catch let p as Cloud.Problem {
                switch p {
                case .wrong(let c): problem = "YI did not accept this email and password (code \(c))."
                case .noCamera: problem = "You're signed in, but this account has no camera."
                case .unusable: problem = "Your camera is a type that Lamha can't connect to yet."
                case .offline, .expired: problem = "YI's servers can't be reached. Check your internet and try again."
                }
            } catch { problem = "The camera's keys could not be saved in the keychain." }
            busy = false
        }
    }
}
