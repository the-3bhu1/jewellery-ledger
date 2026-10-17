import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/account_menu.dart';
import 'core/tenant_service.dart';
import 'core/theme.dart';

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final TextEditingController _noteController = TextEditingController();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _notesStream;
  // Notes swiped away whose delete hasn't reached the live stream yet. A Dismissible must
  // leave the list immediately, so these are hidden until the stream catches up.
  final Set<String> _pendingDeleteIds = {};
  final List<String> _imagePaths = []; // Photos saved on this phone that are not yet uploaded
  final ImagePicker _picker = ImagePicker();
  final FirebaseFirestore _firestore = Get.find<TenantService>().firestore;
  final Map<String, Future<Uint8List?>> _fullImageCache = {};
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _imagesStream;
  bool _isUploading = false;
  // Shared across screen instances: the Notes tab is rebuilt on every visit, and an
  // upload started by an earlier instance must not be repeated by the new one.
  static final Set<String> _uploadingPaths = {};
  String? _editingNoteId; // Firestore id of the note being edited (an index could shift when other devices change the list)
  bool isNewOrder = true; // Track which section is currently being edited

  // Images live in Firestore (Cloud Storage isn't available on the free Spark plan):
  // a small thumbnail in [_imagesCollection] for the grid, and the full photo under the
  // same document id in [_imageDataCollection], loaded only when opened.
  static const String _imagesCollection = 'noteImages';
  static const String _imageDataCollection = 'noteImageData';
  static const String _notesCollection = 'notes';
  // Per company, so photos taken while signed in to one company never upload to another.
  String get _pendingImagesKey => 'pendingImages_${Get.find<TenantService>().client.code}';
  static const String _legacyPendingImagesKey = 'imagePaths'; // Used before companies existed

  @override
  void initState() {
    super.initState();
    _imagesStream = _firestore.collection(_imagesCollection).orderBy('createdAt').snapshots();
    // Live: notes added, edited or deleted on any device show up here straight away.
    // No orderBy: notes saved before 'createdAt' existed would be left out; they're sorted in build instead.
    _notesStream = _firestore.collection(_notesCollection).snapshots();
    _loadData();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    await _loadImagePaths();
    await _uploadPendingImages();
  }

  Future<void> _loadImagePaths() async {
    final prefs = await SharedPreferences.getInstance();
    // Photos saved by the single-company version of the app belong to the company used on this phone.
    final legacyPaths = prefs.getStringList(_legacyPendingImagesKey);
    if (legacyPaths != null) {
      final merged = {...?prefs.getStringList(_pendingImagesKey), ...legacyPaths}.toList();
      await prefs.setStringList(_pendingImagesKey, merged);
      await prefs.remove(_legacyPendingImagesKey);
    }
    final savedPaths = prefs.getStringList(_pendingImagesKey) ?? [];
    if (!mounted) return;
    setState(() {
      _imagePaths.addAll(savedPaths.where((path) => File(path).existsSync()));
    });
  }

  /// Uploads photos saved on this phone to Firestore so every device can see them.
  /// A photo is removed from this phone only after its upload succeeds; failures are retried next time.
  Future<void> _uploadPendingImages() async {
    if (_isUploading || _imagePaths.isEmpty) return;
    setState(() => _isUploading = true);

    const collection = _imagesCollection;
    const dataCollection = _imageDataCollection;
    final attempted = <String>{};
    int uploaded = 0;
    int failed = 0;

    // Loop until every pending path has been tried, including photos taken while uploading.
    while (true) {
      final path = _imagePaths.where((p) => !attempted.contains(p) && !_uploadingPaths.contains(p)).firstOrNull;
      if (path == null) break;
      attempted.add(path);
      _uploadingPaths.add(path);

      final file = File(path);
      try {
        if (file.existsSync()) {
          final images = await compute(_prepareImageForUpload, await file.readAsBytes());
          // The id comes from the file name, so retrying an interrupted upload overwrites
          // the same documents instead of creating a duplicate.
          final id = _imageIdForPath(path);
          final batch = _firestore.batch();
          batch.set(_firestore.collection(collection).doc(id), {
            'thumb': Blob(images.thumbnail),
            'createdAt': Timestamp.fromDate(file.lastModifiedSync()),
          });
          batch.set(_firestore.collection(dataCollection).doc(id), {'data': Blob(images.full)});
          await batch.commit();
          await file.delete();
          uploaded++;
        }
        _imagePaths.remove(path);
        await _saveImagePaths();
      } catch (e) {
        failed++;
        debugPrint("Error uploading image: $e");
      } finally {
        _uploadingPaths.remove(path);
      }
    }

    if (!mounted) return;
    setState(() => _isUploading = false);
    if (failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("$failed image(s) couldn't be uploaded. They are kept on this phone and will be retried.")),
      );
    } else if (uploaded > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(uploaded == 1 ? "Image uploaded" : "$uploaded images uploaded")),
      );
    }
  }

  Future<void> _addOrUpdateNote() async {
    final text = _noteController.text.trim();
    if (text.isEmpty) return;
    final notes = _firestore.collection(_notesCollection);
    final editingId = _editingNoteId;
    final category = isNewOrder ? 'newOrder' : 'repair';

    // Clear straight away: the live stream shows the change instantly (even offline),
    // and Firestore syncs it to the other devices in the background.
    setState(() {
      _editingNoteId = null;
      _noteController.clear();
    });

    try {
      if (editingId != null) {
        await notes.doc(editingId).update({'text': text});
      } else {
        await notes.add({'text': text, 'category': category, 'createdAt': Timestamp.now()});
      }
    } on FirebaseException catch (e) {
      if (!mounted) return;
      // Give the text back so it isn't lost; tapping the arrow again saves it as a new note.
      if (_noteController.text.isEmpty) _noteController.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.code == 'not-found'
              ? "This note was deleted on another device. Tap the arrow to save it as a new note."
              : "Couldn't save note: ${e.message}"),
        ),
      );
    }
  }

  Future<void> _deleteNote(_Note note) async {
    setState(() {
      _pendingDeleteIds.add(note.id);
      if (_editingNoteId == note.id) {
        _editingNoteId = null;
        _noteController.clear();
      }
    });

    final doc = _firestore.collection(_notesCollection).doc(note.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text("Note deleted"),
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (mounted) setState(() => _pendingDeleteIds.remove(note.id));
            doc.set(note.data); // Restores the note, with its original id, on every device.
          },
        ),
      ),
    );

    try {
      await doc.delete();
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() => _pendingDeleteIds.remove(note.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't delete note: ${e.message}")),
      );
    }
  }

  Future<void> _openCamera() async {
    try {
      final XFile? image = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1920, imageQuality: 80);
      if (image != null) {
        // Keep a local copy until the upload succeeds, so the photo isn't lost if the network fails.
        final appDir = await getApplicationDocumentsDirectory();
        String imageName = DateTime.now().millisecondsSinceEpoch.toString();
        final localPath = "${appDir.path}/$imageName.jpg";

        final file = File(image.path);
        final savedImage = await file.copy(localPath);

        setState(() {
          _imagePaths.add(savedImage.path);
        });

        await _saveImagePaths();
        await _uploadPendingImages();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error capturing image: $e")),
      );
    }
  }

  Future<void> _saveImagePaths() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_pendingImagesKey, _imagePaths);
  }

  Future<void> _confirmDeleteImage(_NoteImage image) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete image?'),
        content: Text(image.isUploaded
            ? 'This image will be deleted for everyone using the app.'
            : 'This image has not been uploaded yet and will be deleted from this phone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed == true) await _deleteImage(image);
  }

  Future<void> _deleteImage(_NoteImage image) async {
    try {
      if (image.isUploaded) {
        final batch = _firestore.batch();
        batch.delete(_firestore.collection(_imagesCollection).doc(image.id));
        batch.delete(_firestore.collection(_imageDataCollection).doc(image.id));
        await batch.commit();
        _fullImageCache.remove(image.id);
      } else {
        if (_isUploading) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Please wait for the upload to finish")),
          );
          return;
        }
        final file = File(image.localPath!);
        if (file.existsSync()) file.deleteSync();
        setState(() {
          _imagePaths.remove(image.localPath);
        });
        await _saveImagePaths();
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Image deleted")),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error deleting image: $e")),
      );
    }
  }

  /// Fetches the full-size photo for [id], at most once per screen visit.
  Future<Uint8List?> _loadFullImage(String id) {
    return _fullImageCache.putIfAbsent(id, () async {
      final doc = await _firestore.collection(_imageDataCollection).doc(id).get();
      final data = doc.data()?['data'];
      return data is Blob ? data.bytes : null;
    });
  }

  void _openGallery(List<_NoteImage> images, int index) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PhotoViewGallery(
          pageController: PageController(initialPage: index),
          pageOptions: images.map((image) {
            return PhotoViewGalleryPageOptions.customChild(
              child: image.isUploaded
                  ? FutureBuilder<Uint8List?>(
                      future: _loadFullImage(image.id!),
                      builder: (context, snapshot) => Stack(
                        alignment: Alignment.center,
                        children: [
                          // Show the thumbnail until the full photo has loaded.
                          Image.memory(snapshot.data ?? image.thumbnail!, fit: BoxFit.contain, gaplessPlayback: true),
                          if (snapshot.connectionState == ConnectionState.waiting)
                            const CircularProgressIndicator(color: Colors.white),
                        ],
                      ),
                    )
                  : Image.file(File(image.localPath!), fit: BoxFit.contain),
              minScale: PhotoViewComputedScale.contained,
              maxScale: PhotoViewComputedScale.covered * 2,
            );
          }).toList(),
          scrollPhysics: const BouncingScrollPhysics(),
          backgroundDecoration: const BoxDecoration(
            color: Colors.black,
          ),
          enableRotation: true,
        ),
      ),
    );
  }

  void _editNote(_Note note) {
    setState(() {
      _noteController.text = note.text; // Populate the text field with the note's text
      _editingNoteId = note.id;
    });
  }

  void _selectSection(bool newOrder) {
    setState(() {
      isNewOrder = newOrder;
      _editingNoteId = null; // Stop editing when switching sections
      _noteController.clear();
    });
  }

  static String _noteTime(Timestamp? createdAt) {
    if (createdAt == null) return '';
    final time = createdAt.toDate();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    if (day == today) return 'Today, ${DateFormat('h:mm a').format(time)}';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday, ${DateFormat('h:mm a').format(time)}';
    return DateFormat('d MMM yyyy').format(time);
  }

  Widget _sectionButton(String label, bool selected, VoidCallback onTap) {
    return Expanded(
      child: Material(
        color: selected ? AppColors.surface : Colors.transparent,
        elevation: selected ? 1 : 0,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: 42,
            child: Center(
              child: Text(label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? AppColors.plum : AppColors.inkSoft,
                  )),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notes', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        actions: const [AccountMenu()],
        actionsPadding: const EdgeInsets.only(right: 8), // Same edge as the wholesaler list's avatar
        automaticallyImplyLeading: false,
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _notesStream,
        builder: (context, snapshot) {
          final docs = snapshot.data?.docs ?? <QueryDocumentSnapshot<Map<String, dynamic>>>[];
          // Forget swiped notes once the stream no longer has them.
          _pendingDeleteIds.retainWhere((id) => docs.any((doc) => doc.id == id));
          final visibleDocs = [for (final doc in docs) if (!_pendingDeleteIds.contains(doc.id)) doc];
          int countOf(String category) => visibleDocs.where((doc) => doc.data()['category'] == category).length;
          final category = isNewOrder ? 'newOrder' : 'repair';
          final notes = [
            for (final doc in visibleDocs)
              if (doc.data()['category'] == category) _Note.fromDoc(doc),
          ];
          // Older notes have no 'createdAt'; keep them first, in their existing order.
          final sortedNotes = [
            ...notes.where((note) => note.createdAt == null),
            ...notes.where((note) => note.createdAt != null).toList()
              ..sort((a, b) => a.createdAt!.compareTo(b.createdAt!)),
          ];

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: AppColors.segment, borderRadius: BorderRadius.circular(16)),
                child: Row(
                  children: [
                    _sectionButton('New orders · ${countOf('newOrder')}', isNewOrder, () => _selectSection(true)),
                    const SizedBox(width: 4),
                    _sectionButton('Repairs · ${countOf('repair')}', !isNewOrder, () => _selectSection(false)),
                  ],
                ),
              ),
              // Notes and photos share the space equally.
              Expanded(
                child: snapshot.hasError
                    ? Center(child: Text("Couldn't load notes: ${snapshot.error}", textAlign: TextAlign.center))
                    : !snapshot.hasData
                        ? const Center(child: CircularProgressIndicator())
                        : sortedNotes.isEmpty
                            ? Center(
                                child: Text(isNewOrder ? 'No new order notes' : 'No repair notes',
                                    style: const TextStyle(color: AppColors.muted)))
                            : ListView.separated(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                itemCount: sortedNotes.length,
                                separatorBuilder: (context, index) => const SizedBox(height: 8),
                                itemBuilder: (context, index) {
                                  final note = sortedNotes[index];
                                  final when = _noteTime(note.createdAt);
                                  final editing = note.id == _editingNoteId;
                                  return Dismissible(
                                    key: ValueKey(note.id),
                                    direction: DismissDirection.endToStart,
                                    onDismissed: (direction) => _deleteNote(note), // Delete note on swipe
                                    background: Container(
                                      decoration: BoxDecoration(
                                          color: AppColors.due, borderRadius: BorderRadius.circular(16)),
                                      alignment: Alignment.centerRight,
                                      padding: const EdgeInsets.symmetric(horizontal: 20),
                                      child: const Icon(Icons.delete_outline, color: Colors.white),
                                    ),
                                    child: Card(
                                      clipBehavior: Clip.antiAlias,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        side: BorderSide(
                                            color: editing ? AppColors.plum : AppColors.line, width: editing ? 1.5 : 1),
                                      ),
                                      child: InkWell(
                                        onTap: () => _editNote(note), // Trigger edit on tap
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Container(
                                                width: 6,
                                                height: 6,
                                                margin: const EdgeInsets.only(top: 8, right: 12),
                                                decoration: const BoxDecoration(
                                                    color: AppColors.goldDeep, shape: BoxShape.circle),
                                              ),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(note.text, style: const TextStyle(fontSize: 15, height: 1.4)),
                                                    if (when.isNotEmpty)
                                                      Padding(
                                                        padding: const EdgeInsets.only(top: 4),
                                                        child: Text(when,
                                                            style:
                                                                const TextStyle(fontSize: 12, color: AppColors.muted)),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
              ),
              Expanded(child: _photos()),
              _inputBar(),
            ],
          );
        },
      ),
    );
  }

  Widget _photos() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _imagesStream,
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? <QueryDocumentSnapshot<Map<String, dynamic>>>[];
        final uploadedIds = {for (final doc in docs) doc.id};
        final images = [
          for (final doc in docs)
            if (doc.data()['thumb'] is Blob) _NoteImage(id: doc.id, thumbnail: (doc.data()['thumb'] as Blob).bytes),
          // Skip photos already uploaded, or removed by an earlier instance of this screen.
          for (final path in _imagePaths)
            if (!uploadedIds.contains(_imageIdForPath(path)) && File(path).existsSync()) _NoteImage(localPath: path),
        ];

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Photos', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Text(_isUploading ? 'Uploading…' : 'Shared with everyone · hold to delete',
                        style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                  ],
                ),
              ),
              if (_isUploading) const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator()),
              if (snapshot.hasError)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text("Couldn't load shared images: ${snapshot.error}",
                      style: const TextStyle(color: AppColors.due)),
                ),
              Expanded(
                child: images.isEmpty
                    ? Center(
                        child: !snapshot.hasData && !snapshot.hasError
                            ? const CircularProgressIndicator()
                            : const Text('No photos yet. Tap the camera to add one.',
                                style: TextStyle(color: AppColors.muted)),
                      )
                    : GridView.builder(
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 6,
                          mainAxisSpacing: 6,
                        ),
                        itemCount: images.length,
                        itemBuilder: (context, index) {
                          final image = images[index];
                          return GestureDetector(
                            onTap: () => _openGallery(images, index),
                            onLongPress: () => _confirmDeleteImage(image),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  image.isUploaded
                                      ? Image.memory(image.thumbnail!, fit: BoxFit.cover, gaplessPlayback: true)
                                      : Image.file(File(image.localPath!), fit: BoxFit.cover, cacheWidth: 400),
                                  // Marks photos that are only on this phone so far.
                                  if (!image.isUploaded)
                                    Positioned(
                                      left: 6,
                                      bottom: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(
                                            color: AppColors.ink, borderRadius: BorderRadius.circular(999)),
                                        child: Text(_isUploading ? 'Uploading…' : 'Not uploaded',
                                            style: const TextStyle(
                                                fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white)),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _inputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: const BoxDecoration(
        color: AppColors.ground,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          IconButton.outlined(
            tooltip: 'Take photo',
            onPressed: _openCamera,
            icon: const Icon(Icons.photo_camera_outlined, color: AppColors.plum),
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              side: const BorderSide(color: AppColors.line),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _noteController,
              textCapitalization: TextCapitalization.sentences,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: _editingNoteId != null
                    ? 'Edit note'
                    : (isNewOrder ? 'Add a new order note' : 'Add a repair note'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppColors.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppColors.plum, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: _editingNoteId != null ? 'Save changes' : 'Save note',
            onPressed: _addOrUpdateNote,
            icon: Icon(_editingNoteId != null ? Icons.check : Icons.arrow_forward),
            style: IconButton.styleFrom(
              backgroundColor: AppColors.plum,
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A text note from Firestore.
class _Note {
  final String id;
  final String text;
  final Timestamp? createdAt;
  final Map<String, dynamic> data; // Kept so an undone delete restores the note exactly.

  _Note.fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc)
      : id = doc.id,
        text = doc.data()['text'] as String? ?? '',
        createdAt = doc.data()['createdAt'] is Timestamp ? doc.data()['createdAt'] as Timestamp : null,
        data = doc.data();
}

/// A notes image: either uploaded to Firestore ([id] and [thumbnail] set) or still only on this phone ([localPath] set).
class _NoteImage {
  final String? id;
  final Uint8List? thumbnail;
  final String? localPath;

  const _NoteImage({this.id, this.thumbnail, this.localPath});

  bool get isUploaded => id != null;
}

/// Firestore document id for a photo saved on this phone (its file name, e.g. "1729171234567").
String _imageIdForPath(String path) => path.split('/').last.replaceAll(RegExp(r'\.jpg$'), '');

// A Firestore document can hold at most 1 MiB, so leave room for the other fields.
const int _maxImageBytes = 900 * 1024;

/// Runs in a background isolate: shrinks a photo into a full-size JPEG that fits in a
/// Firestore document, plus a small thumbnail for the grid.
({Uint8List full, Uint8List thumbnail}) _prepareImageForUpload(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw Exception('Unsupported image format');
  final image = img.bakeOrientation(decoded);

  Uint8List encode(int maxSide, int quality) {
    final resized = image.width <= maxSide && image.height <= maxSide
        ? image
        : image.width >= image.height
            ? img.copyResize(image, width: maxSide)
            : img.copyResize(image, height: maxSide);
    return img.encodeJpg(resized, quality: quality);
  }

  var full = encode(1600, 80);
  for (final (maxSide, quality) in [(1280, 70), (1024, 60), (800, 50)]) {
    if (full.length <= _maxImageBytes) break;
    full = encode(maxSide, quality);
  }
  if (full.length > _maxImageBytes) throw Exception('Image is too large to upload');

  return (full: full, thumbnail: encode(300, 60));
}