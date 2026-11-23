/* Recur dock — the knob panel, built from a recur_state JSON string. Plain Qt (no OBS): the dock
 * (recur_dock.cpp) binds it to a source; tools/dock_preview.cpp renders it offscreen from canned JSON.
 * Every user action leaves through a callback; nothing here writes to a source. */
#pragma once

#include "dock/rc_knob.h"

#include <QtCore/QElapsedTimer>
#include <QtCore/QHash>
#include <QtCore/QJsonObject>
#include <QtCore/QStringList>
#include <QtCore/QVariant>
#include <QtCore/QVector>
#include <QtWidgets/QWidget>

#include <functional>

class QComboBox;
class QLabel;
class QPushButton;
class QToolButton;
class QVBoxLayout;
class QGridLayout;
class QJsonArray;
class RcCombo;

class RcPanel : public QWidget {
public:
	explicit RcPanel(QWidget *parent = nullptr);

	/* Updates the panel from recur_state JSON: labels, ranges, dimming, presets, edited dot, readout and
	 * the controls' values (a control under the user's hand keeps its own). The patch section is rebuilt
	 * only when the patch's controls change. Returns true if any shown value moved (a glide is on). */
	bool applyState(const QByteArray &json);
	/* no source bound: only the source picker and `message` */
	void setEmpty(const QString &message);
	bool isEmpty() const { return m_empty; }

	/* the Recur sources (uuid, name) and the bound one */
	void setSources(const QVector<QPair<QString, QString>> &sources, const QString &currentUuid);
	/* input source names (besides "None") and the current one */
	void setInputs(const QStringList &names, const QString &current);
	/* the selected preset's stored values (key -> 1 or 3 floats): double-click goes back to these;
	 * keys absent fall back to the control's default */
	void setPresetValues(const QHash<QString, QVector<double>> &values);
	/* OBS missed render frames lately: the readout shows a "dropping frames" warning */
	void setLagging(bool lagging);

	/* a control turned: key -> double (core, macros, float/int uniforms), bool (toggles) or
	 * qlonglong (colours, the settings' 0xAABBGGRR int) */
	std::function<void(const QString &key, const QVariant &value)> onSet;
	std::function<void(const QString &uuid)> onSource;
	std::function<void(const QString &id)> onPreset;
	std::function<void(const QString &name)> onInput;
	std::function<void()> onSave, onSaveAs, onRevert, onDelete, onEditCode;
	/* a picker is about to open: refresh its list */
	std::function<void()> onSourcesPopup, onInputsPopup;

	/* localised text (default: `fallback`); the dock points it at obs_module_text */
	static std::function<QString(const char *key, const char *fallback)> text;

	/* read-only views for the dock and the preview harness */
	QString presetId() const { return m_presetId; }
	QString presetName() const { return m_presetName; }
	QString patch() const { return m_patch; }
	bool edited() const { return m_edited; }
	bool presetIsUser() const;
	RcControl *control(const QString &key) const { return m_controls.value(key, nullptr); }
	int patchRebuilds() const { return m_patchRebuilds; }
	/* presets in list order (id), as ◀ ▶ step them */
	QStringList presetOrder() const { return m_presetOrder; }
	void stepPreset(int dir);
	QSize sizeHint() const override;

private:
	void buildStatic();
	void rebuildPresets(const QJsonArray &presets);
	void rebuildPatch(const QJsonArray &uniforms);
	void applyValues(const QJsonObject &values, bool *moved);
	void updatePresetBar();
	void setSectionOpen(QToolButton *b, QWidget *body, bool open);
	RcKnob *makeKnob(const QString &key, const QColor &accent, QWidget *parent);
	void refreshDefaults();
	void updateReadout();

	bool m_empty = true;
	QWidget *m_body = nullptr; /* everything but the source row */
	QLabel *m_emptyLabel = nullptr;
	RcCombo *m_source = nullptr;
	QLabel *m_readout = nullptr;
	QLabel *m_lag = nullptr;
	QPushButton *m_prev = nullptr, *m_next = nullptr;
	QComboBox *m_preset = nullptr;
	QLabel *m_editedDot = nullptr;
	QPushButton *m_save = nullptr, *m_saveAs = nullptr, *m_revert = nullptr, *m_delete = nullptr;
	QGridLayout *m_coreGrid = nullptr, *m_macroGrid = nullptr;
	QVector<RcKnob *> m_core, m_macros;
	RcCombo *m_input = nullptr;
	QToolButton *m_patchToggle = nullptr, *m_codeToggle = nullptr;
	QWidget *m_patchBody = nullptr, *m_codeBody = nullptr;
	QVBoxLayout *m_patchLayout = nullptr;
	QWidget *m_patchContent = nullptr;
	bool m_patchOpen = true, m_codeOpen = false;

	QHash<QString, RcControl *> m_controls; /* by settings key */
	QHash<QString, QVector<double>> m_defs; /* annotation/core defaults (1 or 3 floats) */
	QHash<QString, QVector<double>> m_presetValues;
	QString m_patchSig, m_presetSig;
	QString m_presetId, m_presetName, m_patch;
	QStringList m_presetOrder;
	QHash<QString, bool> m_presetUser;
	bool m_edited = false;
	/* a preset picked here is shown until state reports it (the source applies it on its next tick) */
	void holdPreset(const QString &id);
	QString m_holdId;
	QElapsedTimer m_hold;
	QHash<QString, QString> m_presetNames;
	double m_gpuMs = 0;
	QString m_gpuKind;
	bool m_lagging = false;
	QStringList m_coreKeys;
	QStringList m_inputNames;
	QString m_inputCurrent;
	int m_patchRebuilds = 0;
};

/* the panel in a vertical scroll area, as the dock shows it */
QWidget *rc_panel_wrap(RcPanel *panel, QWidget *parent = nullptr);
/* the settings' colour int (0xAABBGGRR) <-> QColor */
QColor rc_color_from_int(long long v);
long long rc_color_to_int(const QColor &c);
