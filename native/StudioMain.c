/* Run the same virtualenv inside a process with the Studio's Dock and
 * application-switcher identity. argv[0] is the virtualenv interpreter.
 * The installed launcher's identity and TCC grants stay with its parent. */
extern int Py_BytesMain(int, char **);
int main(int argc, char **argv) {
    return Py_BytesMain(argc, argv);
}
