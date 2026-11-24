/* code_preview — the Recur code editor (src/dock/rc_code.*) offscreen: synthetic typing, echo-safe sync,
 * error markers, highlighting, editing keys, then PNGs.
 *
 *   QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORM_PLUGIN_PATH=/Applications/OBS.app/Contents/PlugIns/platforms \
 *     code_preview <patch .glsl> <out dir>
 * Writes <out>/code_ok.png and <out>/code_error.png; prints "PASS <check>" / "FAIL <check>: why" and exits
 * non-zero on any FAIL. */
#include "dock/rc_code.h"

#include <QtCore/QDir>
#include <QtCore/QElapsedTimer>
#include <QtCore/QFile>
#include <QtGui/QKeyEvent>
#include <QtGui/QTextBlock>
#include <QtGui/QTextLayout>
#include <QtWidgets/QApplication>
#include <QtWidgets/QPlainTextEdit>
#include <QtWidgets/QPushButton>

#include <cstdio>

namespace {

int g_fail = 0;

void check(bool ok, const char *name, const QString &why = QString())
{
	if (ok) {
		std::printf("PASS %s\n", name);
	} else {
		std::printf("FAIL %s: %s\n", name, qPrintable(why));
		g_fail++;
	}
}

void pump(int ms)
{
	QElapsedTimer t;
	t.start();
	while (t.elapsed() < ms) {
		QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
		QCoreApplication::sendPostedEvents();
	}
}

void key(QWidget *w, int k, Qt::KeyboardModifiers m = Qt::NoModifier, const QString &text = QString())
{
	QKeyEvent p(QEvent::KeyPress, k, m, text), r(QEvent::KeyRelease, k, m, text);
	QApplication::sendEvent(w, &p);
	QApplication::sendEvent(w, &r);
}

void typeText(QWidget *w, const QString &s)
{
	for (QChar c : s)
		key(w, c.toLatin1() - 'a' + Qt::Key_A, Qt::NoModifier, QString(c));
}

/* the highlighter's format covering [pos] in the document, or an empty format when plain */
QTextCharFormat fmtAt(QPlainTextEdit *e, int pos)
{
	QTextBlock b = e->document()->findBlock(pos);
	const int off = pos - b.position();
	for (const QTextLayout::FormatRange &r : b.layout()->formats())
		if (off >= r.start && off < r.start + r.length)
			return r.format;
	return QTextCharFormat();
}

bool styled(QPlainTextEdit *e, int pos) { return fmtAt(e, pos) != QTextCharFormat(); }

int posOf(QPlainTextEdit *e, const QString &needle, int from = 0) { return e->toPlainText().indexOf(needle, from); }

QPushButton *button(QWidget *w, const char *name) { return w->findChild<QPushButton *>(QString::fromLatin1(name)); }

} // namespace

int main(int argc, char **argv)
{
	QApplication app(argc, argv);
	const QString patchPath = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QString();
	const QString outDir = argc > 2 ? QString::fromLocal8Bit(argv[2]) : QStringLiteral("code_preview_png");
	QDir().mkpath(outDir);

	/* parseErrorLine */
	check(RcCodeEditor::parseErrorLine(QStringLiteral("line 12, col 5: syntax error")) == 12, "parse line+col");
	check(RcCodeEditor::parseErrorLine(QStringLiteral("line 3: bad @range")) == 3, "parse line only");
	check(RcCodeEditor::parseErrorLine(QStringLiteral("internal line 9: x")) == 0, "parse internal line");
	check(RcCodeEditor::parseErrorLine(QString()) == 0, "parse empty");
	check(RcCodeEditor::parseErrorLine(QStringLiteral("oops")) == 0, "parse junk");
	check(RcCodeEditor::parseErrorLine(QStringLiteral("compile failed\nline 7, col 1: a\nline 9: b")) == 7, "parse multi-line");

	RcCodeEditor ed;
	QPlainTextEdit *te = ed.textEdit();
	ed.show();
	int edits = 0;
	QString lastEdit;
	ed.onCodeEdited = [&](const QString &t) { edits++; lastEdit = t; };

	/* setCode */
	ed.setCode(QStringLiteral("float a;\nfloat b;"));
	pump(350);
	check(edits == 0 && ed.code() == QStringLiteral("float a;\nfloat b;"), "setCode silent");

	/* typing */
	te->moveCursor(QTextCursor::End);
	typeText(te, "xyz");
	check(edits == 0, "typing debounced");
	pump(400);
	check(edits == 1 && lastEdit == QStringLiteral("float a;\nfloat b;xyz") && ed.code() == lastEdit, "typing emits once",
	      QString::number(edits) + " " + lastEdit);

	/* echo protection */
	const QString edited = ed.code();
	const int curPos = te->textCursor().position();
	ed.setCode(edited);
	check(ed.code() == edited && te->textCursor().position() == curPos && te->document()->isUndoAvailable(),
	      "echo of own text is a no-op");
	/* a second burst: the first emitted text is then an older emitted text */
	typeText(te, "q");
	pump(400);
	const QString edited2 = ed.code();
	check(edits == 2 && edited2 != edited, "second burst emits");
	check(!ed.setCode(edited) && ed.code() == edited2 && te->document()->isUndoAvailable(),
	      "older emitted text ignored while typing");
	check(ed.setCode(edited2), "setCode of shown text returns true");
	/* a text we never sent (a Revert) is applied at once, even right after typing */
	typeText(te, "w");
	check(ed.setCode(QStringLiteral("reverted\ntext")) && ed.code() == QStringLiteral("reverted\ntext") &&
		      !te->document()->isUndoAvailable(),
	      "foreign text applied within 1 s, clears undo");
	pump(400);
	check(edits == 2, "applied text not re-emitted");
	ed.setCode(edited2);
	pump(1100);
	te->moveCursor(QTextCursor::End);
	ed.setCode(QStringLiteral("a\nb\nc\nd"));
	check(ed.code() == QStringLiteral("a\nb\nc\nd") && !te->document()->isUndoAvailable(), "replace after 1 s clears undo");
	check(te->textCursor().blockNumber() == 1 || te->textCursor().blockNumber() == 3, "replace keeps line (clamped)",
	      QString::number(te->textCursor().blockNumber()));
	check(edits == 2, "replace does not emit");

	/* cursor line kept */
	ed.setCode(QStringLiteral("1\n2\n3\n4\n5\n6"));
	{
		QTextCursor c(te->document()->findBlockByNumber(3));
		te->setTextCursor(c);
		ed.setCode(QStringLiteral("a\nb\nc\nd\ne\nf\ng"));
		check(te->textCursor().blockNumber() == 3, "replace keeps cursor line");
		ed.setCode(QStringLiteral("a\nb"));
		check(te->textCursor().blockNumber() == 1, "cursor line clamped");
	}

	/* errors */
	ed.setCode(QStringLiteral("1\n2\n3\n4\n5"));
	ed.setError(QStringLiteral("line 2, col 1: x"));
	check(ed.errorLine() == 2, "error line 2");
	ed.setError(QStringLiteral("line 999: x"));
	ed.grab();
	check(ed.errorLine() == 999, "error line past end, no crash");
	ed.setError(QStringLiteral("internal line 4: x"));
	check(ed.errorLine() == 0, "internal line no marker");
	ed.setError(QString());
	check(ed.errorLine() == 0, "error cleared");

	/* highlighter */
	ed.setCode(QStringLiteral("uniform float a = 1.0; // @range 0 1\nvec4 generate(vec2 uv) { return hsv2rgb(vec3(a)); }"));
	{
		const int u = posOf(te, "uniform"), v = posOf(te, "vec4"), g = posOf(te, "generate"), h = posOf(te, "hsv2rgb"),
			  n = posOf(te, "1.0"), c = posOf(te, "// @range") + 1, an = posOf(te, "@range");
		const int plain = posOf(te, " a ");
		check(!styled(te, plain + 1), "plain text unstyled");
		check(fmtAt(te, u) != fmtAt(te, plain + 1), "keyword styled");
		check(fmtAt(te, v) != fmtAt(te, plain + 1), "type styled");
		check(fmtAt(te, g) != fmtAt(te, plain + 1), "entry point styled");
		check(fmtAt(te, h) != fmtAt(te, plain + 1), "built-in styled");
		check(fmtAt(te, n) != fmtAt(te, plain + 1) && fmtAt(te, n) != fmtAt(te, u), "number styled");
		check(fmtAt(te, c) != fmtAt(te, plain + 1) && fmtAt(te, c) != fmtAt(te, u), "comment styled");
		check(fmtAt(te, an) != fmtAt(te, c) && fmtAt(te, an).fontWeight() == QFont::Bold, "annotation distinct, bold");
	}

	/* keys */
	pump(1100);
	ed.setCode(QStringLiteral("\tfoo"));
	te->moveCursor(QTextCursor::End);
	key(te, Qt::Key_Return);
	check(te->toPlainText() == QStringLiteral("\tfoo\n\t"), "Enter keeps tab indent", te->toPlainText());
	key(te, Qt::Key_Tab);
	check(te->toPlainText() == QStringLiteral("\tfoo\n\t\t"), "Tab inserts tab");
	pump(1100);
	ed.setCode(QStringLiteral("aa\nbb\ncc"));
	{
		QTextCursor c = te->textCursor();
		c.setPosition(0);
		c.setPosition(4, QTextCursor::KeepAnchor); /* lines 1 and 2 */
		te->setTextCursor(c);
		key(te, Qt::Key_Slash, Qt::ControlModifier, QStringLiteral("/"));
		check(te->toPlainText() == QStringLiteral("// aa\n// bb\ncc"), "Ctrl+/ comments", te->toPlainText());
		key(te, Qt::Key_Slash, Qt::ControlModifier, QStringLiteral("/"));
		check(te->toPlainText() == QStringLiteral("aa\nbb\ncc"), "Ctrl+/ uncomments", te->toPlainText());
	}

	/* Ctrl+S saves */
	{
		int saved = 0;
		ed.onSave = [&] { saved++; };
		key(te, Qt::Key_S, Qt::ControlModifier, QStringLiteral("s"));
		check(saved == 1 && te->toPlainText() == QStringLiteral("aa\nbb\ncc"), "Ctrl+S calls onSave");
		ed.onSave = nullptr;
	}
	/* indented commented line */
	pump(1100);
	ed.setCode(QStringLiteral("\t// aa\n\t//bb"));
	te->selectAll();
	key(te, Qt::Key_Slash, Qt::ControlModifier, QStringLiteral("/"));
	check(te->toPlainText() == QStringLiteral("\taa\n\tbb"), "Ctrl+/ uncomments indented lines", te->toPlainText());
	ed.setCode(QStringLiteral("aa\nbb\ncc"));

	/* unbound */
	pump(1100);
	edits = 0;
	ed.setBound(false);
	check(te->isReadOnly(), "unbound is read-only");
	te->moveCursor(QTextCursor::End);
	typeText(te, "q");
	key(te, Qt::Key_Return);
	pump(400);
	check(edits == 0 && ed.code() == QStringLiteral("aa\nbb\ncc"), "unbound types nothing");
	ed.setBound(true);

	/* buttons */
	int rv = 0, sv = 0, sa = 0;
	ed.onRevert = [&] { rv++; };
	ed.onSave = [&] { sv++; };
	ed.onSaveAs = [&] { sa++; };
	QPushButton *br = button(&ed, "revert"), *bs = button(&ed, "save"), *ba = button(&ed, "saveAs");
	check(br && bs && ba, "buttons found");
	if (br && bs && ba) {
		br->click();
		bs->click();
		ba->click();
		check(rv == 1 && sv == 1 && sa == 1, "buttons call back");
		/* Revert right after typing: the pending debounced edit must not go out after the click */
		pump(1100);
		edits = 0;
		te->moveCursor(QTextCursor::End);
		typeText(te, "r");
		pump(100);
		br->click();
		pump(400);
		check(edits == 0 && rv == 2, "revert drops the pending edit", QString::number(edits));
		/* a revert from elsewhere (the dock's B): dropPendingEdit cancels the pending debounce */
		pump(1100);
		typeText(te, "s");
		pump(100);
		ed.dropPendingEdit();
		pump(400);
		check(edits == 0, "dropPendingEdit cancels the pending edit", QString::number(edits));
	}

	/* PNGs */
	QString patch = "uniform float a = 1.0; // @range 0 1\nvec4 generate(vec2 uv) { return vec4(a); }\n";
	QFile f(patchPath);
	if (!patchPath.isEmpty() && f.open(QIODevice::ReadOnly))
		patch = QString::fromUtf8(f.readAll());
	else
		check(false, "patch file readable", patchPath);
	pump(1100);
	ed.setTitle(QStringLiteral("Cells"));
	ed.setCode(patch);
	ed.setError(QString());
	ed.resize(900, 600);
	pump(50);
	check(ed.grab().save(outDir + "/code_ok.png"), "write code_ok.png");
	ed.setError(QStringLiteral("line 9, col 3: syntax error, unexpected '}'"));
	pump(50);
	check(ed.grab().save(outDir + "/code_error.png"), "write code_error.png");
	check(ed.windowTitle().contains("Cells"), "window title");

	/* a long error must not widen the window */
	{
		RcCodeEditor w2;
		w2.setError(QString());
		const int base = w2.minimumSizeHint().width();
		w2.setError(QString(400, QLatin1Char('x')));
		check(w2.minimumSizeHint().width() <= base, "long error does not widen minimumSizeHint",
		      QString::number(base) + " -> " + QString::number(w2.minimumSizeHint().width()));
	}

	/* the emitted-text list is bounded to 8: the oldest of 10 bursts is no longer an echo, the recent ones are */
	{
		RcCodeEditor w3;
		QStringList sent;
		w3.onCodeEdited = [&](const QString &t) { sent << t; };
		w3.setCode(QStringLiteral("s"));
		w3.show();
		QPlainTextEdit *t3 = w3.textEdit();
		t3->moveCursor(QTextCursor::End);
		for (int i = 0; i < 10; i++) {
			typeText(t3, "k");
			pump(400);
		}
		check(sent.size() == 10, "ten bursts emitted", QString::number(sent.size()));
		const QString shown = w3.code();
		check(!w3.setCode(sent[8]), "recent emitted text still an echo");
		check(w3.code() == shown && w3.setCode(sent[0]) && w3.code() == sent[0], "oldest emitted text evicted (list capped at 8)");
	}

	std::printf(g_fail ? "%d FAILED\n" : "all passed\n", g_fail);
	return g_fail ? 1 : 0;
}
